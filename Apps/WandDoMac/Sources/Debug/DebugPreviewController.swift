import AppKit
import Observation
import SwiftUI
import WandDoCore

/// 本機免連線測試：滑鼠代替 Pencil 懸浮，面板按鈕代替 Squeeze 與四向 Flick。
/// 走的是和 iPad 指令相同的 `WandDoEngine` 路徑。
@MainActor
@Observable
final class DebugPreviewController: NSObject, NSWindowDelegate {
    var isGrabbing = false
    var simulateReduceMotion = false {
        didSet { model?.overlay.reduceMotionOverride = simulateReduceMotion ? true : nil }
    }
    var targetDescription = "尚未指到任何視窗"
    var castAvailable = false

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var mouseMonitor: Any?
    @ObservationIgnored private var lastMouse = CGPoint.zero

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    // MARK: 開關

    func start() {
        guard let model, panel == nil else { return }
        model.engine.targetTTL = .infinity   // Debug 時目標保持到你換另一個視窗
        refresh()

        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseMoved() }
        }
        showPanel(model: model)
        model.engine.showDemoOrb()
    }

    func stop() {
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        if isGrabbing { toggleGrab() }
        simulateReduceMotion = false
        model?.engine.targetTTL = 3
        model?.overlay.hideImmediately()
        let closing = panel
        panel = nil
        closing?.delegate = nil
        closing?.close()
    }

    func windowWillClose(_ notification: Notification) {
        // 使用者按了面板的關閉鈕。
        panel = nil
        if model?.isDebugPreviewOn == true { model?.isDebugPreviewOn = false }
    }

    // MARK: 滑鼠 → 光球

    private func mouseMoved() {
        guard let model else { return }
        let appKit = NSEvent.mouseLocation
        if let panel, panel.frame.contains(appKit) { return }   // 在面板上時保留原目標
        lastMouse = model.displayMonitor.quartzPoint(fromAppKit: appKit)
        model.engine.hover(at: lastMouse)
        refresh()
    }

    private func refresh() {
        guard let model else { return }
        if let target = model.engine.currentTarget {
            targetDescription = target.title.map { "\(target.ownerName)「\($0)」" } ?? target.ownerName
        } else {
            targetDescription = "尚未指到任何視窗"
        }
        castAvailable = model.displayMonitor.displays.count > 1
    }

    // MARK: 面板按鈕

    func toggleGrab() {
        guard let model else { return }
        if isGrabbing {
            model.engine.endGrab()
        } else {
            model.engine.beginGrab(at: lastMouse)
        }
        isGrabbing.toggle()
        refresh()
    }

    func flick(_ action: WindowAction) {
        guard let model else { return }
        Task {
            await model.engine.perform(action)
            refresh()
        }
    }

    func cast() {
        guard let model, let target = model.engine.defaultCastTarget() else { return }
        flick(.cast(toDisplay: target))
    }

    func showOrb() {
        model?.engine.showDemoOrb()
    }

    // MARK: 面板

    private func showPanel(model: AppModel) {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 10),
            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "WandDo Debug 預覽"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.contentViewController = NSHostingController(rootView: DebugPanelView(debug: self, model: model))
        panel.setContentSize(panel.contentViewController?.view.fittingSize ?? NSSize(width: 320, height: 420))

        if let main = NSScreen.screens.first {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: main.visibleFrame.maxX - size.width - 24, y: main.visibleFrame.maxY - size.height - 24))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }
}
