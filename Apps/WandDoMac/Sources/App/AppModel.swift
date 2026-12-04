import AppKit
import AVFoundation
import Observation
import WandDoCore

struct ActivityEntry: Identifiable {
    let id = UUID()
    let date = Date()
    let text: String
}

/// 全 App 的狀態與元件組裝。
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    // MARK: 可觀察狀態

    var theme: WandDoTheme {
        didSet {
            guard theme != oldValue else { return }
            theme.save()
            overlay.setTheme(theme)
            server.setTheme(theme)   // 即時同步給已連線的 iPad
        }
    }

    var isDebugPreviewOn = false {
        didSet {
            guard isDebugPreviewOn != oldValue else { return }
            isDebugPreviewOn ? debug.start() : debug.stop()
        }
    }

    /// 串流目標顯示器偏好。nil = 自動（有副螢幕／虛擬螢幕選副螢幕，否則選主螢幕）。
    var streamDisplayPreference: DisplayID? {
        didSet {
            guard streamDisplayPreference != oldValue else { return }
            Self.save(streamDisplayPreference, key: Keys.streamDisplay)
            applyStreamDisplay(reoffer: true)
        }
    }

    // 鏡頭魔杖
    var cameraEnabled: Bool {
        didSet {
            guard cameraEnabled != oldValue else { return }
            UserDefaults.standard.set(cameraEnabled, forKey: Keys.cameraEnabled)
            cameraEnabled ? camera.start() : camera.stop()
        }
    }
    /// 手的移動範圍（佔鏡頭畫面的比例）。
    var cameraReach: Double {
        didSet { UserDefaults.standard.set(cameraReach, forKey: Keys.cameraReach); camera.reach = cameraReach }
    }
    /// 平滑度 0...1。
    var cameraSmoothing: Double {
        didSet { UserDefaults.standard.set(cameraSmoothing, forKey: Keys.cameraSmoothing); camera.smoothing = cameraSmoothing }
    }
    /// 鏡頭魔杖鎖定視窗後，快揮的速度門檻（Mac 螢幕點／秒）。
    var cameraFlickSpeed: Double {
        didSet {
            UserDefaults.standard.set(cameraFlickSpeed, forKey: Keys.cameraFlick)
            if cameraCastSpeed < cameraFlickSpeed + 300 { cameraCastSpeed = cameraFlickSpeed + 300 }
            applyFlickConfiguration()
        }
    }
    var cameraCastSpeed: Double {
        didSet { UserDefaults.standard.set(cameraCastSpeed, forKey: Keys.cameraCast); applyFlickConfiguration() }
    }
    /// 鏡頭魔杖的瞄準範圍。nil = 所有螢幕。
    var trackingDisplayPreference: DisplayID? {
        didSet { Self.save(trackingDisplayPreference, key: Keys.trackingDisplay) }
    }

    private(set) var streamStatus = "未串流"
    private(set) var serverStatus = "尚未啟動"
    private(set) var connectedDevices: [String] = []
    private(set) var trustedDevices: [TrustedDevice] = []
    private(set) var isAccessibilityGranted = Permissions.isAccessibilityGranted
    private(set) var isScreenCaptureGranted = Permissions.isScreenCaptureGranted
    private(set) var cameraAuthorization = CameraWandTracker.authorization
    private(set) var lastEvent = ""
    private(set) var activity: [ActivityEntry] = []
    private(set) var displays: [DisplayInfo] = []
    /// 目前鎖定的視窗描述（例如「已鎖定 Safari」）。nil 表示沒有鎖定。
    private(set) var lockDescription: String?
    /// 最近一次鎖定失敗或需要使用者處理的提示。
    private(set) var lockWarning: String?

    var isCameraGranted: Bool { cameraAuthorization == .authorized }

    // MARK: 元件

    @ObservationIgnored let displayMonitor: DisplayMonitor
    @ObservationIgnored let overlay: MagicOrbOverlayController
    @ObservationIgnored let engine: WandDoEngine
    @ObservationIgnored let video: VideoStreamCoordinator
    @ObservationIgnored let server: ControlServer
    @ObservationIgnored let trustStore = TrustedDeviceStore()
    @ObservationIgnored let windows = WindowPresenter()
    let camera = CameraWandTracker()
    @ObservationIgnored private(set) lazy var debug = DebugPreviewController(model: self)
    @ObservationIgnored private var permissionTimer: Timer?
    @ObservationIgnored private var started = false

    private enum Keys {
        static let streamDisplay = "wanddo.streamDisplayPreference"
        static let trackingDisplay = "wanddo.trackingDisplayPreference"
        static let cameraEnabled = "wanddo.cameraEnabled"
        static let cameraReach = "wanddo.cameraReach"
        static let cameraSmoothing = "wanddo.cameraSmoothing"
        static let cameraFlick = "wanddo.cameraFlickSpeed"
        static let cameraCast = "wanddo.cameraCastSpeed"
    }

    private init() {
        let saved = WandDoTheme.load()
        let defaults = UserDefaults.standard
        theme = saved
        displayMonitor = DisplayMonitor()
        overlay = MagicOrbOverlayController(displayMonitor: displayMonitor, theme: saved)
        engine = WandDoEngine(displayMonitor: displayMonitor, overlay: overlay)
        video = VideoStreamCoordinator(displayMonitor: displayMonitor)
        server = ControlServer(engine: engine, video: video, trustStore: trustStore, theme: saved)

        streamDisplayPreference = Self.load(Keys.streamDisplay)
        trackingDisplayPreference = Self.load(Keys.trackingDisplay)
        cameraEnabled = defaults.bool(forKey: Keys.cameraEnabled)
        cameraReach = defaults.object(forKey: Keys.cameraReach) as? Double ?? 0.7
        cameraSmoothing = defaults.object(forKey: Keys.cameraSmoothing) as? Double ?? 0.5
        cameraFlickSpeed = defaults.object(forKey: Keys.cameraFlick) as? Double ?? Double(WandDoEngine.defaultLocalFlickConfiguration.flickSpeed)
        cameraCastSpeed = defaults.object(forKey: Keys.cameraCast) as? Double ?? Double(WandDoEngine.defaultLocalFlickConfiguration.castSpeed)
    }

    func start() {
        guard !started else { return }
        started = true

        displayMonitor.onChange = { [weak self] in
            guard let self else { return }
            overlay.rebuildPanels()
            displays = displayMonitor.displays
            if !applyStreamDisplay(reoffer: true) { server.broadcastDisplays() }
        }
        video.onChange = { [weak self] in
            guard let self else { return }
            streamStatus = video.statusText
        }
        video.onScreenCapturePermissionNeeded = { [weak self] in
            guard let self else { return }
            windows.showConsole(model: self)
        }
        engine.onEvent = { [weak self] message in
            guard let self else { return }
            lastEvent = message
            activity.insert(ActivityEntry(text: message), at: 0)
            if activity.count > 40 { activity.removeLast(activity.count - 40) }
        }
        engine.onLockChange = { [weak self] state in
            guard let self else { return }
            lockDescription = state.isLocked ? "已鎖定 \(state.appName ?? "視窗")" : nil
            lockWarning = state.isLocked ? nil : state.message
            server.broadcastLock(state)   // iPad 的 HUD 同步顯示
        }
        server.onChange = { [weak self] in self?.syncFromServer() }

        camera.boundsProvider = { [weak self] in self?.trackingBounds ?? .zero }
        camera.onPoint = { [weak self] point in
            guard let self else { return }
            if let point {
                engine.hover(at: point, source: .local)
            } else if let last = engine.lastPointer {
                engine.hover(at: last, ended: true)   // 手離開：光球 1 秒後淡出
            }
        }
        camera.reach = cameraReach
        camera.smoothing = cameraSmoothing
        applyFlickConfiguration()

        displays = displayMonitor.displays
        video.selectedDisplayID = effectiveStreamDisplayID
        server.start()
        syncFromServer()
        refreshPermissions()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }

        if cameraEnabled { camera.start() }
        windows.showConsole(model: self)   // 啟動時一律顯示主控台
        if CommandLine.arguments.contains("--debug-preview") { isDebugPreviewOn = true }
    }

    func stop() {
        camera.stop()   // 關閉鏡頭，綠燈熄滅
        video.stopAll()
        server.stop()
        overlay.hideImmediately()
    }

    // MARK: 同步

    private func syncFromServer() {
        serverStatus = server.statusText
        connectedDevices = server.connectedDeviceNames
        trustedDevices = trustStore.all()
    }

    private func refreshPermissions() {
        isAccessibilityGranted = Permissions.isAccessibilityGranted
        isScreenCaptureGranted = Permissions.isScreenCaptureGranted
        cameraAuthorization = CameraWandTracker.authorization
        // 使用者在系統設定撤銷相機權限時，立刻停掉並反映在開關上。
        if cameraEnabled, cameraAuthorization == .denied || cameraAuthorization == .restricted {
            camera.revokeDueToPermission()
        }
    }

    var statusLine: String {
        if let first = connectedDevices.first {
            return connectedDevices.count > 1 ? "已連線：\(first) 等 \(connectedDevices.count) 台" : "已連線：\(first)"
        }
        return serverStatus
    }

    // MARK: 鏡頭魔杖

    /// 鏡頭魔杖把手的位置映射到哪一塊範圍：指定的螢幕，或所有螢幕的聯集。
    var trackingBounds: CGRect {
        if let id = trackingDisplayPreference, let display = displays.first(where: { $0.id == id }) { return display.bounds }
        return QuartzGeometry.unionBounds(of: displays) ?? .zero
    }

    var cameraStatusText: String {
        switch camera.status {
        case .off: "已關閉"
        case .starting: "啟動中…"
        case .searching: "鏡頭已開啟，請把握著 Apple Pencil 的手舉到鏡頭前"
        case .tracking: "追蹤中"
        case .denied: "尚未允許相機權限"
        case .noCamera: "找不到可用的鏡頭"
        case .failed(let message): "無法啟動：\(message)"
        }
    }

    private func applyFlickConfiguration() {
        var configuration = WandDoEngine.defaultLocalFlickConfiguration
        configuration.flickSpeed = CGFloat(cameraFlickSpeed)
        configuration.castSpeed = CGFloat(cameraCastSpeed)
        engine.flickConfiguration = configuration
    }

    func resetCameraFlickSpeeds() {
        cameraFlickSpeed = Double(WandDoEngine.defaultLocalFlickConfiguration.flickSpeed)
        cameraCastSpeed = Double(WandDoEngine.defaultLocalFlickConfiguration.castSpeed)
    }

    // MARK: 串流目標

    /// 自動模式的預設：有副螢幕（含 BetterDisplay 虛擬螢幕）選第一個副螢幕，單螢幕則選主螢幕方便本機測試。
    var automaticStreamDisplayID: DisplayID? {
        (displays.first { !$0.isPrimary } ?? displays.first { $0.isPrimary } ?? displays.first)?.id
    }

    /// 實際串流的顯示器：使用者的選擇（若螢幕還在），否則自動。
    var effectiveStreamDisplayID: DisplayID? {
        if let preference = streamDisplayPreference, displays.contains(where: { $0.id == preference }) { return preference }
        return automaticStreamDisplayID
    }

    func displayLabel(_ display: DisplayInfo) -> String {
        let pixels = StreamGeometry.outputSize(pointSize: display.bounds.size, backingScale: display.backingScale)
        return "\(display.name)（\(pixels.width)×\(pixels.height)）\(display.isPrimary ? "・主螢幕" : "")"
    }

    var automaticLabel: String {
        automaticStreamDisplayID.flatMap { id in displays.first { $0.id == id } }.map { "自動：\($0.name)" } ?? "自動"
    }

    /// 串流目標改變時：停止舊串流並重新發邀請給已連線的 iPad。
    /// - Returns: 是否真的改變了目標。
    @discardableResult
    private func applyStreamDisplay(reoffer: Bool) -> Bool {
        let target = effectiveStreamDisplayID
        guard target != video.selectedDisplayID else { return false }
        video.stopAll()
        video.selectedDisplayID = target
        if reoffer { server.reofferVideo() }
        return true
    }

    private static func load(_ key: String) -> DisplayID? {
        let raw = UserDefaults.standard.integer(forKey: key)
        return raw > 0 ? DisplayID(raw) : nil
    }

    private static func save(_ id: DisplayID?, key: String) {
        if let id { UserDefaults.standard.set(Int(id), forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
    }

    func forgetDevice(_ device: TrustedDevice) {
        trustStore.forget(clientId: device.clientId)
        syncFromServer()
    }
}
