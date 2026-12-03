import AppKit
import WandDoCore

/// 管理所有顯示器上的覆蓋層面板。輸入與輸出座標一律是 Quartz 全域座標；
/// 只有在這裡才轉成各面板的本地 AppKit 座標。
@MainActor
final class MagicOrbOverlayController {
    private struct Entry {
        let screen: NSScreen
        let panel: OverlayPanel
        let canvas: OrbCanvasView
    }

    private let displayMonitor: DisplayMonitor
    private var entries: [DisplayID: Entry] = [:]
    private var fadeTask: Task<Void, Never>?

    private(set) var theme: WandDoTheme
    /// Debug 預覽用：強制模擬「減少動態效果」。nil 時跟隨系統設定。
    var reduceMotionOverride: Bool? {
        didSet { applyThemeToAll() }
    }

    var isReduceMotionActive: Bool {
        reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    init(displayMonitor: DisplayMonitor, theme: WandDoTheme) {
        self.displayMonitor = displayMonitor
        self.theme = theme
        rebuildPanels()
        // 與 App 同生命週期的單例；觀察者以 weak self 持有，不需要手動移除。
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyThemeToAll() }
        }
    }

    // MARK: 主題

    func setTheme(_ newTheme: WandDoTheme) {
        theme = newTheme
        applyThemeToAll()
    }

    private func applyThemeToAll() {
        let reduce = isReduceMotionActive
        for entry in entries.values { entry.canvas.apply(theme: theme, reduceMotion: reduce) }
    }

    // MARK: 面板

    /// 顯示器組態變動後呼叫：新增、移除、調整 frame。
    func rebuildPanels() {
        let screens = NSScreen.screens
        let liveIDs = Set(screens.compactMap(\.displayID))

        for (id, entry) in entries where !liveIDs.contains(id) {
            entry.panel.orderOut(nil)
            entries[id] = nil
        }
        for screen in screens {
            guard let id = screen.displayID else { continue }
            if let existing = entries[id] {
                existing.panel.setFrame(screen.frame, display: false)
                entries[id] = Entry(screen: screen, panel: existing.panel, canvas: existing.canvas)
                continue
            }
            let panel = OverlayPanel(screen: screen)
            let canvas = OrbCanvasView(frame: NSRect(origin: .zero, size: screen.frame.size))
            canvas.autoresizingMask = [.width, .height]
            panel.contentView = canvas
            canvas.apply(theme: theme, reduceMotion: isReduceMotionActive)
            panel.orderFrontRegardless()
            entries[id] = Entry(screen: screen, panel: panel, canvas: canvas)
        }
    }

    // MARK: 顯示

    /// 更新光球與視窗高亮並（重新）排程淡出。
    /// - Parameters:
    ///   - orbAt: 光球位置（Quartz 全域座標）。
    ///   - highlight: 目標視窗外框（Quartz 全域座標）。
    ///   - grabbed: 是否處於捏起（Squeeze）抓取狀態。
    func show(orbAt point: CGPoint?, highlight: CGRect?, grabbed: Bool) {
        let appKitPoint = point.map { displayMonitor.appKitPoint(fromQuartz: $0) }
        let appKitHighlight = highlight.map { displayMonitor.appKitRect(fromQuartz: $0) }

        for entry in entries.values {
            let origin = entry.screen.frame.origin
            let frame = entry.screen.frame
            let orb = appKitPoint.flatMap { frame.contains($0) ? CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) : nil }
            let box = appKitHighlight.flatMap { $0.intersects(frame) ? $0.offsetBy(dx: -origin.x, dy: -origin.y) : nil }
            entry.canvas.update(orbCenter: orb, highlight: box, grabbed: grabbed)
            entry.canvas.setOpacity(1, duration: 0.12)
        }
        scheduleFade(after: grabbed ? 3 : WandDoConstants.overlayFadeDelay)
    }

    /// 筆尖離開感應區：1 秒後淡出。
    func hoverEnded() {
        scheduleFade(after: WandDoConstants.overlayFadeDelay)
    }

    func hideImmediately() {
        fadeTask?.cancel()
        for entry in entries.values { entry.canvas.setOpacity(0, duration: 0.1) }
    }

    /// 在所有顯示器上畫出跨屏拋擲軌跡。
    func playCast(from: CGPoint, to: CGPoint) {
        let a = displayMonitor.appKitPoint(fromQuartz: from)
        let b = displayMonitor.appKitPoint(fromQuartz: to)
        for entry in entries.values {
            let o = entry.screen.frame.origin
            entry.canvas.playCast(
                from: CGPoint(x: a.x - o.x, y: a.y - o.y),
                to: CGPoint(x: b.x - o.x, y: b.y - o.y)
            )
        }
    }

    private func scheduleFade(after delay: TimeInterval) {
        fadeTask?.cancel()
        fadeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            for entry in self.entries.values {
                entry.canvas.setOpacity(0, duration: WandDoConstants.overlayFadeDuration)
            }
        }
    }
}
