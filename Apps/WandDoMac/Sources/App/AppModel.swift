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
        server = ControlServer(engine: engine, trustStore: trustStore, theme: saved)
    }

    func start() {
        guard !started else { return }
        started = true

        displayMonitor.onChange = { [weak self] in
            guard let self else { return }
            overlay.rebuildPanels()
            displays = displayMonitor.displays
            server.broadcastDisplays()
        }
        engine.onEvent = { [weak self] in self?.lastEvent = $0 }
        server.onChange = { [weak self] in self?.syncFromServer() }

        displays = displayMonitor.displays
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

    func forgetDevice(_ device: TrustedDevice) {
        trustStore.forget(clientId: device.clientId)
        syncFromServer()
    }
}
