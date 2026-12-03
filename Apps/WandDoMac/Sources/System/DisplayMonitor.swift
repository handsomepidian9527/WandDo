import AppKit
import WandDoCore

/// 列舉顯示器並轉成 Quartz 全域左上角座標。顯示器組態變動時通知。
@MainActor
final class DisplayMonitor {
    private(set) var displays: [DisplayInfo] = []
    /// 主螢幕（`NSScreen.screens[0]`）的高度，AppKit ⇄ Quartz 轉換用。
    private(set) var primaryHeight: CGFloat = 0
    var onChange: (() -> Void)?

    init() {
        refresh()
        // 與 App 同生命週期的單例；觀察者以 weak self 持有，不需要手動移除。
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
                self?.onChange?()
            }
        }
    }

    func refresh() {
        let screens = NSScreen.screens
        primaryHeight = screens.first?.frame.height ?? 0
        let mainID = CGMainDisplayID()
        displays = screens.compactMap { screen in
            guard let id = screen.displayID else { return nil }
            return DisplayInfo(
                id: id,
                name: screen.localizedName,
                bounds: CGDisplayBounds(id),
                visibleBounds: QuartzGeometry.quartzRect(fromAppKit: screen.visibleFrame, primaryHeight: primaryHeight),
                backingScale: Double(screen.backingScaleFactor),
                isPrimary: id == mainID
            )
        }
    }

    func display(id: DisplayID) -> DisplayInfo? {
        displays.first { $0.id == id }
    }

    // MARK: 座標轉換（AppKit 與 Quartz 只在這裡互轉）

    func quartzPoint(fromAppKit point: CGPoint) -> CGPoint {
        QuartzGeometry.quartzPoint(fromAppKit: point, primaryHeight: primaryHeight)
    }

    func appKitPoint(fromQuartz point: CGPoint) -> CGPoint {
        QuartzGeometry.appKitPoint(fromQuartz: point, primaryHeight: primaryHeight)
    }

    func appKitRect(fromQuartz rect: CGRect) -> CGRect {
        QuartzGeometry.appKitRect(fromQuartz: rect, primaryHeight: primaryHeight)
    }
}
