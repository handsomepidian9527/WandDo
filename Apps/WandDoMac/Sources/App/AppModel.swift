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

    /// 內建的 iPad 專用延伸虛擬螢幕（開啟後優先串流它）。
    var virtualDisplayEnabled: Bool {
        didSet {
            guard virtualDisplayEnabled != oldValue else { return }
            UserDefaults.standard.set(virtualDisplayEnabled, forKey: Keys.virtualDisplay)
            applyVirtualDisplay()
        }
    }
    /// 虛擬螢幕的狀態或失敗原因（給主控台顯示）。
    private(set) var virtualDisplayStatus: String?
    @ObservationIgnored private let virtualDisplay: any VirtualDisplayProviding = VirtualDisplayService()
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
        didSet { UserDefaults.standard.set(cameraReach, forKey: Keys.cameraReach); hands.reach = cameraReach }
    }
    /// 平滑度 0...1。
    var cameraSmoothing: Double {
        didSet { UserDefaults.standard.set(cameraSmoothing, forKey: Keys.cameraSmoothing); hands.smoothing = cameraSmoothing }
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

    // 手勢
    /// 手部模式：僅右手／僅左手／自動單手／雙手。
    var handMode: HandMode {
        didSet { UserDefaults.standard.set(handMode.rawValue, forKey: Keys.handMode); hands.mode = handMode }
    }
    /// 切到雙手模式之前用的單手模式。關掉雙手模式時回到這裡。
    private var lastSingleHandMode: HandMode {
        didSet { UserDefaults.standard.set(lastSingleHandMode.rawValue, forKey: Keys.lastSingleHandMode) }
    }
    /// 雙手模式開關。只有使用者自己打開才會切換；關掉時回到原本的單手模式。
    var twoHandEnabled: Bool {
        get { handMode == .twoHand }
        set {
            if newValue, handMode != .twoHand {
                lastSingleHandMode = handMode
                handMode = .twoHand
            } else if !newValue, handMode == .twoHand {
                handMode = lastSingleHandMode == .twoHand ? .autoSingle : lastSingleHandMode
            }
        }
    }
    /// 單掌橫拂要做什麼。
    var palmSwipeAction: PalmSwipeAction {
        didSet { UserDefaults.standard.set(palmSwipeAction.rawValue, forKey: Keys.palmSwipe); hands.palmSwipeAction = palmSwipeAction }
    }
    /// 瞄準方式：徒手（自然舉手，預設）或自由指向／持筆。
    var aimStyle: AimStyle {
        didSet { UserDefaults.standard.set(aimStyle.rawValue, forKey: Keys.aimStyle); hands.aimStyle = aimStyle }
    }
    /// 左右手在你的環境裡顛倒時打開。
    var invertChirality: Bool {
        didSet { UserDefaults.standard.set(invertChirality, forKey: Keys.invertChirality); hands.invertChirality = invertChirality }
    }
    /// 辨識信心門檻：低於這個值就暫停手勢動作（只保留預覽）。
    var handMinimumConfidence: Double {
        didSet { UserDefaults.standard.set(handMinimumConfidence, forKey: Keys.handConfidence); hands.minimumConfidence = Float(handMinimumConfidence) }
    }
    /// 忽略區：各邊忽略鏡頭畫面的比例。預設忽略下方 25%（鍵盤）。
    var ignoreTop: Double { didSet { saveIgnoreRegion() } }
    var ignoreBottom: Double { didSet { saveIgnoreRegion() } }
    var ignoreLeft: Double { didSet { saveIgnoreRegion() } }
    var ignoreRight: Double { didSet { saveIgnoreRegion() } }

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
    let hands: HandCoordinator
    @ObservationIgnored let trustStore = TrustedDeviceStore()
    @ObservationIgnored let windows = WindowPresenter()
    let camera = CameraWandTracker()
    /// 本機人臉防護（沒人、多人、轉太側、認主）。
    let faceGuard = FaceGuardController()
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
        static let handMode = "wanddo.handMode"
        static let aimStyle = "wanddo.aimStyle"
        static let invertChirality = "wanddo.invertChirality"
        static let handConfidence = "wanddo.handMinimumConfidence"
        static let lastSingleHandMode = "wanddo.lastSingleHandMode"
        static let palmSwipe = "wanddo.palmSwipeAction"
        static let virtualDisplay = "wanddo.virtualDisplayEnabled"
        static let ignoreTop = "wanddo.ignoreTop"
        static let ignoreBottom = "wanddo.ignoreBottom"
        static let ignoreLeft = "wanddo.ignoreLeft"
        static let ignoreRight = "wanddo.ignoreRight"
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
        virtualDisplayEnabled = defaults.bool(forKey: Keys.virtualDisplay)
        cameraReach = defaults.object(forKey: Keys.cameraReach) as? Double ?? 0.8
        cameraSmoothing = defaults.object(forKey: Keys.cameraSmoothing) as? Double ?? 0.55
        cameraFlickSpeed = defaults.object(forKey: Keys.cameraFlick) as? Double ?? Double(WandDoEngine.defaultLocalFlickConfiguration.flickSpeed)
        cameraCastSpeed = defaults.object(forKey: Keys.cameraCast) as? Double ?? Double(WandDoEngine.defaultLocalFlickConfiguration.castSpeed)

        hands = HandCoordinator(engine: engine)
        handMode = defaults.string(forKey: Keys.handMode).flatMap(HandMode.init(rawValue:)) ?? .autoSingle
        lastSingleHandMode = defaults.string(forKey: Keys.lastSingleHandMode).flatMap(HandMode.init(rawValue:)) ?? .autoSingle
        aimStyle = defaults.string(forKey: Keys.aimStyle).flatMap(AimStyle.init(rawValue:)) ?? .sword
        invertChirality = defaults.bool(forKey: Keys.invertChirality)
        handMinimumConfidence = defaults.object(forKey: Keys.handConfidence) as? Double ?? 0.35
        palmSwipeAction = defaults.string(forKey: Keys.palmSwipe).flatMap(PalmSwipeAction.init(rawValue:)) ?? .switchSpace
        let region = ActiveTrackingRegion.default
        ignoreTop = defaults.object(forKey: Keys.ignoreTop) as? Double ?? region.top
        ignoreBottom = defaults.object(forKey: Keys.ignoreBottom) as? Double ?? region.bottom
        ignoreLeft = defaults.object(forKey: Keys.ignoreLeft) as? Double ?? region.left
        ignoreRight = defaults.object(forKey: Keys.ignoreRight) as? Double ?? region.right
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
        engine.onEvent = { [weak self] message in self?.record(message) }
        engine.onLockChange = { [weak self] state in
            guard let self else { return }
            lockDescription = state.isLocked ? "已鎖定 \(state.appName ?? "視窗")" : nil
            lockWarning = state.isLocked ? nil : state.message
            server.broadcastLock(state)   // iPad 的 HUD 同步顯示
            hands.noteLock(state)         // 手勢狀態機與視窗引擎的鎖定狀態保持一致
        }
        server.onChange = { [weak self] in self?.syncFromServer() }
        server.onRemoteHands = { [weak self] frame in self?.hands.ingestRemote(frame) }
        server.onPadDisconnected = { [weak self] in self?.hands.clearRemote() }

        // 兩個鏡頭（Mac、iPad）都走同一條：忽略區 → 慣用手過濾 → 融合 → 手勢狀態機
        hands.boundsForSource = { [weak self] in self?.trackingBounds(for: $0) ?? .zero }
        hands.onEvent = { [weak self] message in self?.record(message) }
        hands.mode = handMode
        hands.aimStyle = aimStyle
        hands.invertChirality = invertChirality
        hands.minimumConfidence = Float(handMinimumConfidence)
        hands.palmSwipeAction = palmSwipeAction
        camera.onFaces = { [weak self] result in
            guard let self else { return }
            faceGuard.handle(result, padFace: hands.recentPadFace)
        }
        faceGuard.onSettingsChange = { [weak self] settings in self?.camera.setFaceSettings(settings) }
        faceGuard.requestCapture = { [weak self] in self?.camera.requestEnrollmentCapture() }
        faceGuard.cameraRunningProvider = { [weak self] in self?.camera.status.isRunning ?? false }
        faceGuard.onPauseChange = { [weak self] reason in self?.hands.setFaceGuardPause(reason) }
        faceGuard.start()
        faceGuard.pushSettingsNow()
        hands.reach = cameraReach
        hands.smoothing = cameraSmoothing
        hands.region = ActiveTrackingRegion(top: ignoreTop, bottom: ignoreBottom, left: ignoreLeft, right: ignoreRight)
        camera.onFrame = { [weak self] frame, faceBoxes in
            guard let self else { return }
            if frame.hands.isEmpty && !camera.status.isRunning { hands.clearLocal() }
            hands.ingestLocal(frame, faceBoxes: faceBoxes)
        }
        hands.start()
        applyFlickConfiguration()

        displays = displayMonitor.displays
        if virtualDisplayEnabled { applyVirtualDisplay() }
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

    /// 加入最近動作紀錄。
    private func record(_ message: String) {
        lastEvent = message
        activity.insert(ActivityEntry(text: message), at: 0)
        if activity.count > 40 { activity.removeLast(activity.count - 40) }
    }

    private func saveIgnoreRegion() {
        let defaults = UserDefaults.standard
        defaults.set(ignoreTop, forKey: Keys.ignoreTop)
        defaults.set(ignoreBottom, forKey: Keys.ignoreBottom)
        defaults.set(ignoreLeft, forKey: Keys.ignoreLeft)
        defaults.set(ignoreRight, forKey: Keys.ignoreRight)
        hands.region = ActiveTrackingRegion(top: ignoreTop, bottom: ignoreBottom, left: ignoreLeft, right: ignoreRight)
    }

    /// 忽略區恢復預設（下方 25%）。
    func resetIgnoreRegion() {
        let region = ActiveTrackingRegion.default
        ignoreTop = region.top; ignoreBottom = region.bottom; ignoreLeft = region.left; ignoreRight = region.right
    }

    func stop() {
        virtualDisplay.destroy()   // 不留下幽靈螢幕
        faceGuard.stop()
        hands.stop()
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
    /// 目前的螢幕設定能不能做出「Mac 與 iPad 各顯示不同內容」的延伸桌面。
    var workspaceAssessment: WorkspaceAssessment {
        let states = displays.map {
            WorkspaceDisplayState(id: $0.id, name: $0.name, isPrimary: $0.isPrimary, isMirrored: CGDisplayIsInMirrorSet($0.id) != 0)
        }
        return WorkspaceAssessment.assess(displays: states, streamedID: effectiveStreamDisplayID)
    }

    /// Safari 自動化的授權狀態（不會觸發授權視窗）。
    var safariAutomationText: String {
        switch SafariTabService.automationState() {
        case .notRunning: "Safari 沒有在執行。第一次使用分頁操作時，系統會詢問是否允許 WandDo 控制 Safari。"
        case .undetermined: "尚未授權。第一次使用分頁操作時，系統會詢問是否允許 WandDo 控制 Safari。"
        case .denied: "已被拒絕。請到 系統設定 > 隱私權與安全性 > 自動化，允許 WandDo 控制 Safari。"
        case .granted: "已允許。"
        }
    }

    var trackingBounds: CGRect { trackingBounds(for: hands.activeSource) }

    private func trackingBounds(for source: CameraSource?) -> CGRect {
        CameraPointMapper.trackingBounds(source: source, displays: displays, streamedID: effectiveStreamDisplayID,
                                         macPreference: trackingDisplayPreference, padActive: hands.padCameraActive)
    }

    var cameraStatusText: String {
        switch camera.status {
        case .off: "已關閉"
        case .starting: "啟動中…"
        case .searching: "鏡頭已開啟，畫面中沒有看到手"
        case .tracking: "追蹤中：\(hands.summary)"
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
        // 開啟內建虛擬螢幕時，優先串流它（iPad 看到的是獨立的延伸桌面，不是鏡像）。
        if virtualDisplayEnabled, let id = virtualDisplay.displayID, displays.contains(where: { $0.id == id }) { return id }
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
    /// 依開關建立或移除虛擬螢幕。螢幕出現或消失後，`displayMonitor.onChange` 會更新串流目標。
    private func applyVirtualDisplay() {
        guard virtualDisplayEnabled else {
            virtualDisplay.destroy()
            virtualDisplayStatus = nil
            return
        }
        do {
            let id = try virtualDisplay.create(VirtualDisplaySpec())
            virtualDisplayStatus = "已建立（顯示器 \(id)）：到「系統設定 > 顯示器」可以調整它的位置。"
        } catch {
            virtualDisplayEnabled = false   // 先關掉開關（會清除狀態文字），再寫入失敗原因
            virtualDisplayStatus = "無法建立虛擬螢幕：\(error.localizedDescription)"
        }
    }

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
