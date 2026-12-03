import Foundation
import Network

/// Video Channel 的傳輸層：動態 port 的 `NWListener`、sessionToken 驗證、抗塞車送出。
/// 不含擷取與編碼（那些在 WandDoMac / `H264Encoder`），所以可以用 loopback 完整測試。
///
/// 執行緒：所有狀態都在內部序列佇列上；公開方法可從任何執行緒呼叫。
public final class VideoTransportServer: @unchecked Sendable {

    public enum Event: Sendable, Equatable {
        case clientAuthenticated(SessionToken)
        case clientDisconnected(SessionToken)
        /// 至少一個連線需要新的 IDR（新連線、或塞車恢復後）。
        case keyframeNeeded
        /// 未通過驗證而被中斷的連線（憑證錯誤、逾時、或格式不對）。
        case connectionRejected(RejectReason)
    }

    public enum RejectReason: Sendable, Equatable {
        case badToken
        case authTimeout
        case protocolViolation
        case tooManyUnauthenticated
    }

    public struct Configuration: Sendable {
        /// 連入後必須在這段時間內送出正確的 auth。
        public var authTimeout: TimeInterval = 5
        /// 已發出的憑證有效時間。
        public var tokenLifetime: TimeInterval = 30
        public var maxInFlight = 3
        public var maxUnauthenticated = 8
        public init() {}
    }

    /// 可變狀態只會在 `queue` 上讀寫，因此可以安全地跨閉包傳遞。
    private final class Client: @unchecked Sendable {
        let id = UUID()
        let connection: NWConnection
        var token: SessionToken?
        var gate: VideoBackpressureGate
        var authTimer: DispatchWorkItem?
        init(connection: NWConnection, maxInFlight: Int) {
            self.connection = connection
            self.gate = VideoBackpressureGate(maxInFlight: maxInFlight)
        }
    }

    private let configuration: Configuration
    private let queue = DispatchQueue(label: "wanddo.video.transport")
    private let onEvent: @Sendable (Event) -> Void
    private var listener: NWListener?
    private var clients: [UUID: Client] = [:]
    private var pending: [(token: SessionToken, expires: Date)] = []

    public init(configuration: Configuration = Configuration(), onEvent: @escaping @Sendable (Event) -> Void) {
        self.configuration = configuration
        self.onEvent = onEvent
    }

    // MARK: 啟動／停止

    /// 開始監聽動態 port（0）。已在監聽則回傳現有 port。
    public func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { self.startOnQueue(continuation) }
        }
    }

    private func startOnQueue(_ continuation: CheckedContinuation<UInt16, Error>) {
        if let listener, let port = listener.port {
            continuation.resume(returning: port.rawValue)
            return
        }
        do {
            let listener = try NWListener(using: WandDoNetwork.videoParameters(), on: .any)
            // 狀態回呼只會在內部佇列上序列呼叫；resumed 只在該佇列存取。
            nonisolated(unsafe) var resumed = false
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if !resumed, let port = listener.port {
                        resumed = true
                        continuation.resume(returning: port.rawValue)
                    }
                case .failed(let error):
                    if !resumed { resumed = true; continuation.resume(throwing: error) }
                    self.stop()
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            continuation.resume(throwing: error)
        }
    }

    /// 關閉監聽與所有連線，並作廢尚未使用的憑證。
    public func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
            self.pending.removeAll()
            for client in self.clients.values { self.drop(client, notify: true) }
        }
    }

    // MARK: 憑證

    /// 登記一個將被使用的憑證（單次、有時效）。
    public func expectSession(_ token: SessionToken) {
        queue.async {
            let now = Date()
            self.pending.removeAll { $0.expires < now }
            self.pending.append((token, now.addingTimeInterval(self.configuration.tokenLifetime)))
        }
    }

    /// 作廢憑證，並中斷使用該憑證的連線。
    public func revoke(_ token: SessionToken) {
        queue.async {
            self.pending.removeAll { $0.token == token }
            for client in self.clients.values where client.token == token { self.drop(client, notify: true) }
        }
    }

    // MARK: 送出

    /// 把一幀送給所有已驗證的連線。關鍵幀前會先送 SPS/PPS。
    /// - Parameter parameterSets: 關鍵幀必須提供；非關鍵幀忽略。
    public func broadcast(_ frame: EncodedVideoFrame, parameterSets: H264ParameterSets?) {
        queue.async {
            for client in self.clients.values where client.token != nil {
                self.send(frame, parameterSets: parameterSets, to: client)
            }
        }
    }

    private func send(_ frame: EncodedVideoFrame, parameterSets: H264ParameterSets?, to client: Client) {
        guard client.gate.submit(isKeyframe: frame.isKeyframe) == .send else { return }
        if frame.isKeyframe, let parameterSets {
            // SPS/PPS 每次 IDR 前都送，iPad 隨時能重建 CMVideoFormatDescription。
            client.connection.sendVideoPacket(.parameterSets(parameterSets))
        }
        client.connection.sendVideoPacket(.frame(frame)) { [weak self, weak client] _ in
            guard let self, let client else { return }
            self.queue.async {
                client.gate.completed()
                self.requestKeyframeIfNeeded(client)
            }
        }
    }

    private func requestKeyframeIfNeeded(_ client: Client) {
        if client.gate.needsKeyframeRequest() { onEvent(.keyframeNeeded) }
    }

    // MARK: 連線

    private func accept(_ connection: NWConnection) {
        let unauthenticated = clients.values.filter { $0.token == nil }.count
        guard unauthenticated < configuration.maxUnauthenticated else {
            connection.cancel()
            onEvent(.connectionRejected(.tooManyUnauthenticated))
            return
        }
        let client = Client(connection: connection, maxInFlight: configuration.maxInFlight)
        clients[client.id] = client

        connection.stateUpdateHandler = { [weak self, weak client] state in
            guard let self, let client else { return }
            switch state {
            case .failed, .cancelled: self.queue.async { self.drop(client, notify: true) }
            default: break
            }
        }
        connection.start(queue: queue)

        let timer = DispatchWorkItem { [weak self, weak client] in
            guard let self, let client, client.token == nil else { return }
            self.reject(client, .authTimeout)
        }
        client.authTimer = timer
        queue.asyncAfter(deadline: .now() + configuration.authTimeout, execute: timer)

        receive(client)
    }

    private func receive(_ client: Client) {
        client.connection.receiveVideoPacket { [weak self, weak client] result in
            guard let self, let client else { return }
            self.queue.async {
                guard self.clients[client.id] != nil else { return }
                switch result {
                case .failure:
                    // 驗證前收到無法解析的資料算違規；已驗證後只是連線結束。
                    if client.token == nil { self.reject(client, .protocolViolation) } else { self.drop(client, notify: true) }
                case .success(let packet):
                    self.handle(packet, from: client)
                }
            }
        }
    }

    private func handle(_ packet: VideoPacket, from client: Client) {
        if client.token == nil {
            // 第一個封包必須是正確的 auth。
            guard case .auth(let presented) = packet else { return reject(client, .protocolViolation) }
            let now = Date()
            pending.removeAll { $0.expires < now }
            // 不提早結束，逐一比對，避免從回應時間推測憑證內容。
            var matchIndex: Int?
            for (i, entry) in pending.enumerated() where entry.token.matches(presented) { matchIndex = i }
            guard let index = matchIndex else { return reject(client, .badToken) }

            let token = pending.remove(at: index).token   // 單次使用
            client.token = token
            client.authTimer?.cancel()
            onEvent(.clientAuthenticated(token))
            requestKeyframeIfNeeded(client)
        }
        // 已驗證後 Pad 不需要再送東西；忽略內容，繼續讀取以偵測斷線。
        receive(client)
    }

    private func reject(_ client: Client, _ reason: RejectReason) {
        onEvent(.connectionRejected(reason))
        drop(client, notify: false)
    }

    private func drop(_ client: Client, notify: Bool) {
        guard clients.removeValue(forKey: client.id) != nil else { return }
        client.authTimer?.cancel()
        client.connection.stateUpdateHandler = nil
        client.connection.cancel()
        if notify, let token = client.token { onEvent(.clientDisconnected(token)) }
    }
}
