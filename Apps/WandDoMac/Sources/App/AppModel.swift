import AppKit
import Observation
import WandDoCore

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
            Self.saveStreamPreference(streamDisplayPreference)
            applyStreamDisplay(reoffer: true)
        }
    }

    private(set) var streamStatus = "未串流"
    private(set) var serverStatus = "尚未啟動"
    private(set) var connectedDevices: [String] = []
    private(set) var trustedDevices: [TrustedDevice] = []
    private(set) var isAccessibilityGranted = Permissions.isAccessibilityGranted
    private(set) var isScreenCaptureGranted = Permissions.isScreenCaptureGranted
    private(set) var lastEvent = ""
    private(set) var displays: [DisplayInfo] = []

    // MARK: 元件

    @ObservationIgnored let displayMonitor: DisplayMonitor
    @ObservationIgnored let overlay: MagicOrbOverlayController
    @ObservationIgnored let engine: WandDoEngine
    @ObservationIgnored let video: VideoStreamCoordinator
    @ObservationIgnored let server: ControlServer
    @ObservationIgnored let trustStore = TrustedDeviceStore()
    @ObservationIgnored let windows = WindowPresenter()
    @ObservationIgnored private(set) lazy var debug = DebugPreviewController(model: self)
    @ObservationIgnored private var permissionTimer: Timer?
    @ObservationIgnored private var started = false

    private init() {
        let saved = WandDoTheme.load()
        theme = saved
        displayMonitor = DisplayMonitor()
        overlay = MagicOrbOverlayController(displayMonitor: displayMonitor, theme: saved)
        engine = WandDoEngine(displayMonitor: displayMonitor, overlay: overlay)
        video = VideoStreamCoordinator(displayMonitor: displayMonitor)
        server = ControlServer(engine: engine, video: video, trustStore: trustStore, theme: saved)
        streamDisplayPreference = Self.loadStreamPreference()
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
            windows.showSettings(model: self)
        }
        engine.onEvent = { [weak self] in self?.lastEvent = $0 }
        server.onChange = { [weak self] in self?.syncFromServer() }

        displays = displayMonitor.displays
        video.selectedDisplayID = effectiveStreamDisplayID
        server.start()
        syncFromServer()
        refreshPermissions()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }

        if !isAccessibilityGranted { windows.showSettings(model: self) }
        if CommandLine.arguments.contains("--debug-preview") { isDebugPreviewOn = true }
    }

    func stop() {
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
    }

    var statusLine: String {
        if let first = connectedDevices.first {
            return connectedDevices.count > 1 ? "已連線：\(first) 等 \(connectedDevices.count) 台" : "已連線：\(first)"
        }
        return serverStatus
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

    private static let streamPreferenceKey = "wanddo.streamDisplayPreference"

    private static func loadStreamPreference() -> DisplayID? {
        let raw = UserDefaults.standard.integer(forKey: streamPreferenceKey)
        return raw > 0 ? DisplayID(raw) : nil
    }

    private static func saveStreamPreference(_ id: DisplayID?) {
        if let id { UserDefaults.standard.set(Int(id), forKey: streamPreferenceKey) } else { UserDefaults.standard.removeObject(forKey: streamPreferenceKey) }
    }

    func forgetDevice(_ device: TrustedDevice) {
        trustStore.forget(clientId: device.clientId)
        syncFromServer()
    }
}
