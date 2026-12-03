import Foundation
import Network
import WandDoCore

/// 一條 Video TCP 連線：連上後第一個封包送出 sessionToken，之後把收到的封包交給渲染管線。
final class VideoClient: @unchecked Sendable {
    enum Event: Sendable, Equatable {
        /// 連線失敗或逾時。
        case failed(String)
        /// 連線被對方關閉（例如 Mac 拒絕憑證、停止串流）。
        case closed
    }

    private static let connectTimeout: TimeInterval = 6

    private let queue = DispatchQueue(label: "wanddo.pad.video")
    private let connection: NWConnection
    private let token: SessionToken
    private let pipeline: VideoRenderPipeline
    private let onEvent: @Sendable (Event) -> Void
    private let lock = NSLock()
    private var finished = false
    private var ready = false

    /// - Parameter host: 直接使用 Control 連線所解析出的 `NWEndpoint.Host`，
    ///   其中的 IPv6 介面作用域（`%awdl0`、`%anpi0`…）必須原樣保留，否則連不到 link-local 位址。
    init(host: NWEndpoint.Host, port: NWEndpoint.Port, token: SessionToken, pipeline: VideoRenderPipeline,
         onEvent: @escaping @Sendable (Event) -> Void) {
        self.connection = NWConnection(host: host, port: port, using: WandDoNetwork.videoParameters())
        self.token = token
        self.pipeline = pipeline
        self.onEvent = onEvent
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.lock.withLock { self.ready = true }
                // 第一個封包必須是 auth，否則 Mac 會立刻斷線。
                self.connection.sendVideoPacket(.auth(self.token))
                self.receive()
            case .failed(let error):
                self.finish(.failed(error.localizedDescription))
            case .cancelled:
                self.finish(.closed)
            default:
                break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.connectTimeout) { [weak self] in
            guard let self, !self.lock.withLock({ self.ready }) else { return }
            self.finish(.failed("影像連線逾時"))
        }
    }

    func stop() {
        lock.withLock { finished = true }   // 主動停止不回報事件
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    private func receive() {
        connection.receiveVideoPacket { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let packet):
                self.pipeline.handle(packet)
                self.receive()
            case .failure:
                self.finish(.closed)
            }
        }
    }

    private func finish(_ event: Event) {
        let alreadyFinished = lock.withLock { () -> Bool in
            defer { finished = true }
            return finished
        }
        guard !alreadyFinished else { return }
        connection.stateUpdateHandler = nil
        connection.cancel()
        onEvent(event)
    }
}
