import AppKit
import CoreGraphics
import WandDoCore

/// 用 `CGWindowListCopyWindowInfo` 取得全域 z-order 與 `(pid, bounds)`（公開 API）。
/// 回傳的 frame 已經是 Quartz 全域座標，不需轉換。
@MainActor
final class WindowScanner {
    private let displayMonitor: DisplayMonitor
    private var cache: [WindowInfo] = []
    private var cacheTime = Date.distantPast

    init(displayMonitor: DisplayMonitor) {
        self.displayMonitor = displayMonitor
    }

    /// 由最前到最後的一般視窗（layer 0）。排除本 App 自己的視窗。
    /// - Parameter maxAge: 快取秒數。Hover 事件頻率高，避免每次都掃描。
    func windows(maxAge: TimeInterval = 0.05) -> [WindowInfo] {
        if Date().timeIntervalSince(cacheTime) <= maxAge { return cache }
        cache = scan()
        cacheTime = Date()
        return cache
    }

    func invalidate() {
        cacheTime = .distantPast
    }

    func topWindow(at point: CGPoint) -> WindowInfo? {
        windows().first { $0.frame.contains(point) }
    }

    func window(id: WindowID) -> WindowInfo? {
        windows().first { $0.id == id }
    }

    private func scan() -> [WindowInfo] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let displays = displayMonitor.displays

        return list.compactMap { entry in
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  ((entry[kCGWindowAlpha as String] as? Double) ?? 1) > 0.01,
                  let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  pid != ownPID,
                  let number = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: boundsDict),
                  frame.width >= 40, frame.height >= 40
            else { return nil }

            let title = entry[kCGWindowName as String] as? String   // 需「螢幕錄製」權限才有值
            return WindowInfo(
                id: number,
                pid: pid,
                ownerName: (entry[kCGWindowOwnerName as String] as? String) ?? "未知 App",
                title: (title?.isEmpty == false) ? title : nil,
                frame: frame,
                displayID: QuartzGeometry.display(mostlyContaining: frame, in: displays)?.id
            )
        }
    }
}
