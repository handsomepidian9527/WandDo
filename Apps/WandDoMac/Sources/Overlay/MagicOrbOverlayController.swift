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

    func showSnapPreview(_ frame: CGRect?) {
        let converted = frame.map { displayMonitor.appKitRect(fromQuartz: $0) }
        for entry in entries.values {
            let screen = entry.screen.frame
            let local = converted.flatMap { $0.intersects(screen) ? $0.offsetBy(dx: -screen.minX, dy: -screen.minY) : nil }
            entry.canvas.setSnapPreview(local)
        }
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

    // MARK: 浮動面板與狀態提示

    /// 面板是否顯示中。顯示時覆蓋層不會自動淡出。
    private(set) var isPaletteVisible = false

    /// 顯示（或收起）浮動面板。座標為 Quartz 全域座標。
    func showPalette(layout: PaletteLayout?, highlighted: Int?) {
        isPaletteVisible = layout != nil
        for entry in entries.values {
            guard let layout else {
                entry.canvas.setPalette(panel: nil, cells: [])
                continue
            }
            let origin = entry.screen.frame.origin
            func local(_ quartz: CGRect) -> CGRect {
                displayMonitor.appKitRect(fromQuartz: quartz).offsetBy(dx: -origin.x, dy: -origin.y)
            }
            let panel = displayMonitor.appKitRect(fromQuartz: layout.frame)
            guard panel.intersects(entry.screen.frame) else {
                entry.canvas.setPalette(panel: nil, cells: [])
                continue
            }
            let cells = layout.items.indices.map { index in
                OrbCanvasView.PaletteCell(
                    rect: local(layout.itemFrame(at: index)),
                    title: layout.items[index].title,
                    highlighted: index == highlighted)
            }
            entry.canvas.setPalette(panel: local(layout.frame), cells: cells)
        }
        if layout != nil {
            fadeTask?.cancel()
            for entry in entries.values { entry.canvas.setOpacity(1, duration: 0.12) }
        }
    }

    /// 雙手模式下，每隻手的位置標記（Quartz 全域座標）。
    struct HandMarker: Equatable {
        enum Style: Equatable {
            /// 主手（瞄準、拖曳）。
            case primary
            /// 另一隻手（加入縮放）。
            case secondary
            /// 看得到但看不清楚。
            case unclear
            /// 看得到但沒有使用（附原因）。
            case ignored
        }
        var point: CGPoint
        var text: String
        var style: Style
    }

    private var lastMarkers: [HandMarker] = []

    /// 更新雙手標記。不會改變覆蓋層的淡入淡出：只有在光球顯示時（瞄準、抓取、縮放）才看得到。
    func showHandMarkers(_ markers: [HandMarker]) {
        guard markers != lastMarkers else { return }
        lastMarkers = markers
        for entry in entries.values {
            let frame = entry.screen.frame
            let local: [OrbCanvasView.Marker] = markers.compactMap { marker in
                let p = displayMonitor.appKitPoint(fromQuartz: marker.point)
                guard frame.contains(p) else { return nil }
                return OrbCanvasView.Marker(center: CGPoint(x: p.x - frame.origin.x, y: p.y - frame.origin.y), text: marker.text, style: marker.style)
            }
            entry.canvas.setHandMarkers(local)
        }
    }

    /// 在光球附近顯示一行狀態提示；`text` 為 nil 時隱藏。
    func showChip(_ text: String?, near point: CGPoint?) {
        let appKitPoint = point.map { displayMonitor.appKitPoint(fromQuartz: $0) }
        for entry in entries.values {
            let frame = entry.screen.frame
            let local = appKitPoint.flatMap { frame.contains($0) ? CGPoint(x: $0.x - frame.origin.x, y: $0.y - frame.origin.y) : nil }
            entry.canvas.setChip(local == nil ? nil : text, near: local)
        }
    }

    private func scheduleFade(after delay: TimeInterval) {
        if isPaletteVisible { return }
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
