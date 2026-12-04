import AppKit
import Network
import os
import WandDoCore

/// Control Channel 伺服器：Bonjour `_wanddo._tcp`、每條連線一個 `PeerAuthorizer`。
///
/// 所有 Network.framework 回呼都排在主佇列，再以 `MainActor.assumeIsolated` 進入主執行緒隔離，
/// 因此引擎與覆蓋層可以同步呼叫，事件順序也不會被打亂。
@MainActor
final class ControlServer {
    @MainActor
    private final class Peer {
        let id = UUID()
        let connection: NWConnection
        var authorizer = PeerAuthorizer()
        var handshake: Handshake?
        var videoToken: SessionToken?
        var isClosed = false
        var helloTimeout: Task<Void, Never>?
        init(connection: NWConnection) { self.connection = connection }
    }

    private static let maxPeers = 8
    private static let helloTimeoutSeconds: Double = 10

    private let engine: WandDoEngine
    private let video: VideoStreamCoordinator
    private let displayMonitor: DisplayMonitor
    private let trustStore: TrustedDeviceStore
    private let approvals = ApprovalPresenter()
    private let log = Logger(subsystem: "dev.wanddo.mac", category: "control")

    private var listener: NWListener?
    private var peers: [UUID: Peer] = [:]
    private var pollTimer: Timer?
    private var lastWindows: [WindowInfo] = []
    private var sequence: UInt64 = 0

    private(set) var theme: WandDoTheme
    private(set) var statusText = "尚未啟動"
    /// 連線狀態或信任清單變動時呼叫。
    var onChange: (() -> Void)?
    /// iPad 前鏡頭協作追蹤送來的手部關鍵點摘要（不含影像）。
    var onRemoteHands: ((HandFrame) -> Void)?
    /// 已核准的 iPad 離線（用來清掉它的手部資料）。
    var onPadDisconnected: (() -> Void)?

    /// 目前串流到 iPad 的顯示器，隨 Display／Handshake 回應一起通知 iPad。
    var streamedDisplayID: DisplayID? { video.selectedDisplayID }

    init(engine: WandDoEngine, video: VideoStreamCoordinator, trustStore: TrustedDeviceStore, theme: WandDoTheme) {
        self.engine = engine
        self.video = video
        self.displayMonitor = engine.displayMonitor
        self.trustStore = trustStore
        self.theme = theme
    }

    /// 已核准、可操作的裝置名稱。
    var connectedDeviceNames: [String] {
        peers.values.filter { $0.authorizer.isTrusted }.compactMap { $0.handshake?.deviceName }
    }

    // MARK: 啟動／停止

    func start() {
        guard listener == nil else { return }
        do {
            let listener = try NWListener(using: WandDoNetwork.controlParameters())
            let name = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
            listener.service = NWListener.Service(name: name, type: WandDoConstants.bonjourServiceType)
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated { self?.listenerStateChanged(state) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            statusText = "無法啟動連線服務：\(error.localizedDescription)"
            log.error("listener start failed: \(error.localizedDescription, privacy: .public)")
            onChange?()
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for peer in peers.values { close(peer) }
        statusText = "已停止"
        onChange?()
    }

    private func listenerStateChanged(_ state: NWListener.State) {
        switch state {
        case .ready: statusText = "等待 iPad 連線"
        case .failed(let error): statusText = "連線服務失敗：\(error.localizedDescription)"; listener = nil
        case .cancelled: statusText = "已停止"
        default: break
        }
        onChange?()
    }

    // MARK: 對外廣播

    func setTheme(_ newTheme: WandDoTheme) {
        theme = newTheme
        broadcast(.themeChanged(newTheme))
    }

    /// 把鎖定狀態同步給所有已核准的 iPad（HUD 顯示「已鎖定 App」或失敗原因，並觸發筆身觸覺）。
    func broadcastLock(_ state: LockState) {
        broadcast(.lockState(state))
    }

    func broadcastDisplays() {
        broadcast(displaySnapshot())
    }

    private func displaySnapshot() -> ControlMessage {
        sequence &+= 1
        return .displaySnapshot(DisplaySnapshot(sequence: sequence, displays: displayMonitor.displays, streamedDisplayID: streamedDisplayID))
    }

    private func windowSnapshot(_ windows: [WindowInfo]) -> ControlMessage {
        sequence &+= 1
        return .windowSnapshot(WindowSnapshot(sequence: sequence, windows: windows))
    }

    /// 只送給已核准的連線。
    private func broadcast(_ message: ControlMessage) {
        for peer in peers.values where peer.authorizer.isTrusted && !peer.isClosed {
            peer.connection.sendControl(message)
        }
    }

    // MARK: 連線

    private func accept(_ connection: NWConnection) {
        guard peers.count < Self.maxPeers else {
            connection.cancel()
            return
        }
        let peer = Peer(connection: connection)
        peers[peer.id] = peer

        connection.stateUpdateHandler = { [weak self, weak peer] state in
            MainActor.assumeIsolated {
                guard let self, let peer else { return }
                switch state {
                case .failed, .cancelled: self.close(peer)
                default: break
                }
            }
        }
        connection.start(queue: .main)

        // 沒有在時限內完成握手的連線直接中斷，避免佔用資源。
        peer.helloTimeout = Task { [weak self, weak peer] in
            try? await Task.sleep(for: .seconds(Self.helloTimeoutSeconds))
            guard !Task.isCancelled, let self, let peer, case .awaitingHello = peer.authorizer.state else { return }
            self.close(peer)
        }
        receiveNext(peer)
    }

    private func receiveNext(_ peer: Peer) {
        peer.connection.receiveControlMessage { [weak self, weak peer] result in
            MainActor.assumeIsolated {
                guard let self, let peer, !peer.isClosed else { return }
                switch result {
                case .success(let message):
                    self.handle(message, from: peer)
                    if !peer.isClosed { self.receiveNext(peer) }
                case .failure:
                    self.close(peer)   // 連線錯誤或收到無法解析的 JSON
                }
            }
        }
    }

    private func close(_ peer: Peer) {
        guard !peer.isClosed else { return }
        peer.isClosed = true
        peer.helloTimeout?.cancel()
        peer.connection.cancel()
        peers[peer.id] = nil
        if let token = peer.videoToken { video.revoke(token) }
        if peer.authorizer.isTrusted {
            engine.reset()
            onPadDisconnected?()
        }
        let trustedCount = peers.values.filter { $0.authorizer.isTrusted }.count
        if trustedCount == 0 { stopPolling() }
        video.trustedPeerCountChanged(trustedCount)   // 歸零時停止 SCStream 並關閉影像監聽
        onChange?()
    }

    // MARK: 訊息處理

    private func handle(_ message: ControlMessage, from peer: Peer) {
        let store = trustStore
        let outputs = peer.authorizer.receive(message) { store.isTrusted(clientId: $0) }
        process(outputs, from: peer)
    }

    private func process(_ outputs: [PeerAuthorizer.Output], from peer: Peer) {
        for output in outputs {
            switch output {
            case .reply(let status, let reason):
                peer.connection.sendControl(.helloAck(HandshakeAck(status: status, reason: reason, theme: theme, streamedDisplayID: streamedDisplayID, codec: status == .accepted ? .h264 : nil)))

            case .needsApproval(let hello):
                requestApproval(for: hello, peer: peer)

            case .persistTrust(let hello):
                trustStore.trust(TrustedDevice(clientId: hello.clientId, deviceName: hello.deviceName))
                onChange?()

            case .trustEstablished(let hello):
                peer.handshake = hello
                peer.helloTimeout?.cancel()
                trustStore.updateName(hello.deviceName, for: hello.clientId)
                peer.connection.sendControl(displaySnapshot())
                lastWindows = engine.scanner.windows(maxAge: 0)
                peer.connection.sendControl(windowSnapshot(lastWindows))
                startPolling()
                offerVideo(to: peer)
                onChange?()

            case .deliver(let command):
                dispatch(command)

            case .dropped(let reason):
                log.notice("dropped message: \(String(describing: reason), privacy: .public)")

            case .disconnect:
                // 稍等一下讓前面的拒絕回覆送出去再斷線。
                Task { [weak self, weak peer] in
                    try? await Task.sleep(for: .milliseconds(250))
                    if let self, let peer { self.close(peer) }
                }
            }
        }
    }

    private func requestApproval(for hello: Handshake, peer: Peer) {
        Task { [weak self, weak peer] in
            guard let self else { return }
            let allowed = await approvals.request(deviceName: hello.deviceName, clientId: hello.clientId)
            guard let peer, !peer.isClosed else { return }
            process(allowed ? peer.authorizer.approve() : peer.authorizer.reject(reason: "Mac 使用者拒絕了此裝置"), from: peer)
        }
    }

    /// 只有已授權的指令會走到這裡（`PeerAuthorizer` 保證）。
    private func dispatch(_ command: ControlMessage) {
        switch command {
        case .hover(let event):
            engine.hover(at: event.position, ended: event.phase == .ended, source: .remote)
        case .grab(let event):
            switch event.phase {
            case .began: engine.beginGrab(at: event.position, windowID: event.windowID)   // position 為 nil＝筆在空中，用光球位置
            case .ended, .cancelled: engine.endGrab()
            }
        case .action(let action):
            Task { await engine.perform(action.action, windowID: action.windowID) }
        case .requestKeyframe:
            video.requestKeyframe()
        case .remoteHandObservation(let frame):
            onRemoteHands?(frame)
        case .hello, .helloAck, .displaySnapshot, .windowSnapshot, .themeChanged, .videoOffer, .lockState:
            break   // 不是指令；Authorizer 不會送到這裡
        }
    }

    // MARK: 影像邀請

    /// 對已核准的連線發出 Video 邀請（含單次憑證）。舊憑證會先作廢。
    private func offerVideo(to peer: Peer) {
        if let old = peer.videoToken {
            video.revoke(old)
            peer.videoToken = nil
        }
        Task { [weak self, weak peer] in
            guard let self, let offer = await video.makeOffer() else { return }
            guard let peer, !peer.isClosed, peer.authorizer.isTrusted else {
                video.revoke(offer.sessionToken)   // 等待期間連線已消失
                return
            }
            peer.videoToken = offer.sessionToken
            peer.connection.sendControl(.videoOffer(offer))
        }
    }

    /// 串流目標改變後，重新發邀請給所有已核准的連線。
    func reofferVideo() {
        for peer in peers.values where peer.authorizer.isTrusted && !peer.isClosed {
            offerVideo(to: peer)
        }
        broadcastDisplays()
    }

    // MARK: 視窗快照輪詢

    private func startPolling() {
        guard pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollWindows() }
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func pollWindows() {
        let windows = engine.scanner.windows(maxAge: 0.5)
        guard windows != lastWindows else { return }
        lastWindows = windows
        broadcast(windowSnapshot(windows))
    }
}
