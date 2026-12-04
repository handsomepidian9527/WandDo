import Foundation
import Network
import Observation
import UIKit
import WandDoCore

/// iPad 端連線會話：Control Channel、Video Channel、核准流程、自動重連。
@MainActor
@Observable
final class PadSession {
    enum Phase: Equatable {
        case idle
        case connecting(mac: String)
        /// 首次連線，等待 Mac 使用者核准（Trust-on-First-Use）。
        case awaitingApproval(mac: String)
        case connected(mac: String)
        case rejected(mac: String, reason: String)
        case reconnecting(mac: String, attempt: Int, delay: TimeInterval)

        var macName: String? {
            switch self {
            case .idle: nil
            case .connecting(let m), .awaitingApproval(let m), .connected(let m), .rejected(let m, _), .reconnecting(let m, _, _): m
            }
        }
    }

    private static let controlTimeout: Duration = .seconds(10)
    private static let keyframeRequestInterval: TimeInterval = 0.3

    private(set) var phase: Phase = .idle {
        didSet { if phase != oldValue { syncHandTracking() } }
    }
    private(set) var theme: WandDoTheme = WandDoTheme.load()
    private(set) var displays: [DisplayInfo] = []
    private(set) var streamedDisplayID: DisplayID?
    /// 影像的像素尺寸（取自 SPS）。
    private(set) var videoSize: CGSize?
    private(set) var fps = 0
    /// 已經收到並顯示第一個畫面。
    private(set) var hasVideo = false
    /// Pencil 正在抓取視窗（給 HUD 與邊框顯示用）。
    private(set) var isGrabbed = false
    private(set) var lastEvent: String?
    /// Mac 回報的鎖定狀態（Mac 是唯一真相來源）。
    private(set) var lock = LockState.unlocked
    /// 鎖定失敗等需要使用者注意的提示，數秒後自動消失。
    private(set) var lockWarning: String?

    let settings: PadSettings
    let browser: MacBrowser
    @ObservationIgnored let pipeline = VideoRenderPipeline()
    /// iPad 前鏡頭協作追蹤。
    let handTracker = PadHandTracker()
    /// Pencil 引擎註冊，用來在 Mac 端解鎖（快揮完成、鎖定失敗）時重設自己的狀態並觸發筆身觸覺。
    @ObservationIgnored var onLockState: ((LockState) -> Void)?
    @ObservationIgnored private var warningTask: Task<Void, Never>?

    @ObservationIgnored private var control: NWConnection?
    @ObservationIgnored private var video: VideoClient?
    @ObservationIgnored private var target: DiscoveredMac?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var videoGeneration = 0
    @ObservationIgnored private var backoff = ReconnectBackoff()
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var timeoutTask: Task<Void, Never>?
    @ObservationIgnored private var lastKeyframeRequest = Date.distantPast
    @ObservationIgnored private var isInForeground = true

    init(settings: PadSettings, browser: MacBrowser) {
        self.settings = settings
        self.browser = browser

        pipeline.onStats = { [weak self] fps, size in
            Task { @MainActor in self?.updateStats(fps: fps, size: size) }
        }
        pipeline.onFirstFrame = { [weak self] in
            Task { @MainActor in self?.firstFrameArrived() }
        }
        pipeline.onNeedKeyframe = { [weak self] in
            Task { @MainActor in self?.requestKeyframe() }
        }
        browser.onChange = { [weak self] in self?.autoConnectIfPossible() }
        handTracker.send = { [weak self] frame in self?.send(.remoteHandObservation(frame)) }
    }

    // MARK: 使用者操作

    func connect(to mac: DiscoveredMac) {
        settings.autoConnect = true
        settings.lastMacName = mac.name
        target = mac
        backoff.reset()
        startControl()
    }

    /// 使用者主動中斷：之後不會自動重連。
    func disconnect() {
        settings.autoConnect = false
        reconnectTask?.cancel()
        teardown()
        target = nil
        phase = .idle
    }

    /// 被拒絕或重連失敗後，使用者按「再試一次」。
    func retry() {
        guard target != nil else { return }
        settings.autoConnect = true
        backoff.reset()
        startControl()
    }

    // MARK: Control Channel

    private func startControl() {
        guard let target else { return }
        reconnectTask?.cancel()
        teardown()
        generation += 1
        let gen = generation
        phase = .connecting(mac: target.name)

        // 優先用探索到的最新 endpoint（介面可能已改變）。
        let endpoint = browser.macs.first { $0.name == target.name }?.endpoint ?? target.endpoint
        let connection = NWConnection(to: endpoint, using: WandDoNetwork.controlParameters())
        control = connection
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.controlStateChanged(state, generation: gen) }
        }
        connection.start(queue: .main)

        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: Self.controlTimeout)
            guard !Task.isCancelled, let self, gen == generation, case .connecting = phase else { return }
            controlLost(generation: gen, reason: "連線逾時")
        }
    }

    private func controlStateChanged(_ state: NWConnection.State, generation gen: Int) {
        guard gen == generation else { return }
        switch state {
        case .ready:
            timeoutTask?.cancel()
            sendHello()
            receiveNext(gen)
        case .failed(let error):
            controlLost(generation: gen, reason: error.localizedDescription)
        default:
            break
        }
    }

    private func sendHello() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        control?.sendControl(.hello(Handshake(
            role: .pad,
            clientId: ClientIdentity.clientId(),
            deviceName: UIDevice.current.name,
            appVersion: version,
            supportedCodecs: [.h264]
        )))
    }

    private func receiveNext(_ gen: Int) {
        control?.receiveControlMessage { [weak self] result in
            MainActor.assumeIsolated {
                guard let self, gen == self.generation else { return }
                switch result {
                case .success(let message):
                    self.handle(message)
                    if gen == self.generation { self.receiveNext(gen) }
                case .failure(let error):
                    self.controlLost(generation: gen, reason: error.localizedDescription)
                }
            }
        }
    }

    private func controlLost(generation gen: Int, reason: String) {
        guard gen == generation else { return }
        if case .rejected = phase {   // Mac 拒絕後會主動關閉連線，不要重連
            teardown()
            return
        }
        lastEvent = "連線中斷：\(reason)"
        teardown()
        scheduleReconnect()
    }

    private func handle(_ message: ControlMessage) {
        switch message {
        case .helloAck(let ack):
            applyTheme(ack.theme)
            streamedDisplayID = ack.streamedDisplayID
            let mac = target?.name ?? "Mac"
            switch ack.status {
            case .accepted:
                phase = .connected(mac: mac)
            case .pendingApproval:
                phase = .awaitingApproval(mac: mac)
            case .rejected:
                phase = .rejected(mac: mac, reason: ack.reason ?? "Mac 拒絕了這台 iPad")
                settings.autoConnect = false
            }
        case .themeChanged(let newTheme):
            applyTheme(newTheme)
        case .displaySnapshot(let snapshot):
            displays = snapshot.displays
            streamedDisplayID = snapshot.streamedDisplayID
        case .videoOffer(let offer):
            startVideo(offer)
        case .lockState(let state):
            applyLock(state)
        case .windowSnapshot, .hello, .hover, .grab, .action, .requestKeyframe, .remoteHandObservation:
            break
        }
    }

    // MARK: Video Channel

    /// 以 Control 連線已解析出的位址連到 Video port。
    /// `NWEndpoint.Host` 原樣傳入，IPv6 link-local 的介面作用域（`%awdl0`、`%anpi0`…）才不會遺失。
    private func startVideo(_ offer: VideoOffer) {
        video?.stop()
        video = nil
        guard let connection = control,
              case .hostPort(let host, _)? = connection.currentPath?.remoteEndpoint,
              let port = NWEndpoint.Port(rawValue: offer.port)
        else {
            lastEvent = "無法取得 Mac 的連線位址"
            teardown()
            scheduleReconnect()
            return
        }
        streamedDisplayID = offer.displayId
        videoGeneration += 1
        let videoGen = videoGeneration
        hasVideo = false
        pipeline.reset()

        let client = VideoClient(host: host, port: port, token: offer.sessionToken, pipeline: pipeline) { [weak self] event in
            Task { @MainActor in self?.videoEnded(event, generation: videoGen) }
        }
        video = client
        client.start()
    }

    /// Video 連線意外中斷：依設計重新連線 Control Channel，取得新的 `videoOffer`。
    private func videoEnded(_ event: VideoClient.Event, generation videoGen: Int) {
        guard videoGen == videoGeneration, video != nil else { return }
        switch event {
        case .failed(let reason): lastEvent = "影像中斷：\(reason)"
        case .closed: lastEvent = "影像中斷"
        }
        teardown()
        scheduleReconnect()
    }

    // MARK: 重連

    private func scheduleReconnect() {
        guard settings.autoConnect, let target else {
            phase = .idle
            return
        }
        let delay = backoff.nextDelay()
        phase = .reconnecting(mac: target.name, attempt: backoff.attempt, delay: delay)
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.startControl()
        }
    }

    /// 探索到上次連線的 Mac 時自動連上（啟動後、或 Mac 稍後才上線）。
    private func autoConnectIfPossible() {
        guard settings.autoConnect, case .idle = phase,
              let name = settings.lastMacName,
              let mac = browser.macs.first(where: { $0.name == name })
        else { return }
        connect(to: mac)
    }

    private func teardown() {
        generation += 1
        videoGeneration += 1
        timeoutTask?.cancel()
        control?.stateUpdateHandler = nil
        control?.cancel()
        control = nil
        video?.stop()
        video = nil
        hasVideo = false
        fps = 0
        isGrabbed = false
        lock = .unlocked
        lockWarning = nil
        pipeline.reset()
        updateIdleTimer()
    }

    // MARK: 影像狀態

    private func updateStats(fps: Int, size: CGSize?) {
        self.fps = fps
        if let size { videoSize = size }
    }

    private func firstFrameArrived() {
        guard control != nil else { return }
        hasVideo = true
        backoff.reset()      // 串流真的跑起來了才算穩定
        lastEvent = nil
        updateIdleTimer()
    }

    /// 串流期間保持螢幕恆亮；斷線或離開時還原。
    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = hasVideo && isInForeground
    }

    /// 請 Mac 立刻輸出 IDR（回到前景、渲染器出錯、解碼對不上時）。
    func requestKeyframe() {
        let now = Date()
        guard now.timeIntervalSince(lastKeyframeRequest) >= Self.keyframeRequestInterval else { return }
        lastKeyframeRequest = now
        send(.requestKeyframe)
    }

    // MARK: App 生命週期

    func scenePhaseChanged(active: Bool) {
        isInForeground = active
        updateIdleTimer()
        syncHandTracking()
        guard active else { return }
        // 回到前景：清掉可能已經失效的渲染佇列並要新的關鍵幀，避免黑屏。
        pipeline.flush()
        if case .reconnecting = phase {   // 不必等退避計時
            backoff.reset()
            startControl()
        }
    }

    // MARK: 鎖定狀態

    private func applyLock(_ state: LockState) {
        lock = state
        isGrabbed = state.isLocked
        onLockState?(state)

        warningTask?.cancel()
        if !state.isLocked, let message = state.message {
            lockWarning = message
            warningTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                guard !Task.isCancelled else { return }
                self?.lockWarning = nil
            }
        } else {
            lockWarning = nil
        }
    }

    // MARK: iPad 前鏡頭協作

    /// 只有在「使用者打開了開關、已連線到 Mac、App 在前景」時才啟動前鏡頭；其他情況一律關閉。
    func syncHandTracking() {
        var connected = false
        if case .connected = phase { connected = true }
        if settings.cameraAssist && connected && isInForeground {
            handTracker.start()
        } else {
            handTracker.stop()
        }
    }

    // MARK: 主題

    private func applyTheme(_ newTheme: WandDoTheme) {
        guard newTheme != theme else { return }
        theme = newTheme
        newTheme.save()
    }

    // MARK: Pencil 輸出

    /// 懸浮與觸控需要影像（才能把座標映射到 Mac 螢幕）。
    var canSendPointerEvents: Bool {
        if case .connected = phase, hasVideo { return true }
        return false
    }

    /// Squeeze 只需要連線：空中離屏捏合沒有座標，由 Mac 用光球位置決定。
    var canSendSqueeze: Bool {
        if case .connected = phase { return true }
        return false
    }

    func setGrabbed(_ grabbed: Bool) {
        isGrabbed = grabbed
    }

    func send(_ message: ControlMessage) {
        guard case .connected = phase else { return }
        control?.sendControl(message)
    }
}
