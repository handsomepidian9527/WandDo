import CoreGraphics
import Foundation

// Safari 分頁操作（拆成視窗、跨屏搬移、放進另一個視窗）。
//
// 做法：透過 Safari 公開的 AppleScript 字典（Apple Events）。AppleScript 沒有「搬移分頁」的指令，
// 所以是「以網址在目標處開新分頁／新視窗，成功後才關掉原分頁」。這代表：
//   - 只轉移網址。分頁的捲動位置、表單內容、播放狀態、上一頁歷史不會跟著走。
//   - 沒有網址的分頁（起始頁）、只有一個分頁的視窗，一律不動。
//   - 私密瀏覽視窗請不要使用。
// 這裡只做純邏輯（產生腳本、解析輸出、決定放開時的動作），方便單元測試。

public struct SafariWindow: Sendable, Equatable {
    /// Safari 視窗的 `id`。
    public var id: Int
    /// Quartz 全域座標（左上原點）。AppleScript 的 `bounds` 也是左上原點的 `{left, top, right, bottom}`。
    public var frame: CGRect
    public var tabCount: Int
    /// 目前選取的分頁（1 起算）。取不到時為 0。
    public var currentTabIndex: Int

    public init(id: Int, frame: CGRect, tabCount: Int, currentTabIndex: Int) {
        self.id = id
        self.frame = frame
        self.tabCount = tabCount
        self.currentTabIndex = currentTabIndex
    }
}

public enum SafariScript {
    public static let bundleIdentifier = "com.apple.Safari"

    /// 錯誤碼：沒有可轉移的網址。
    public static let noURLErrorNumber = 1001
    /// 錯誤碼：視窗只有一個分頁。
    public static let singleTabErrorNumber = 1002

    /// 列出所有視窗：每行 `id|left|top|right|bottom|分頁數|目前分頁`。
    public static var listWindows: String {
        """
        tell application "Safari"
            set output to ""
            repeat with i from 1 to count of windows
                try
                    set w to window i
                    set b to bounds of w
                    set n to count of tabs of w
                    set ci to 0
                    try
                        set ci to index of current tab of w
                    end try
                    set output to output & (id of w) & "|" & (item 1 of b) & "|" & (item 2 of b) & "|" & (item 3 of b) & "|" & (item 4 of b) & "|" & n & "|" & ci & linefeed
                end try
            end repeat
            return output
        end tell
        """
    }

    /// 把分頁拆成新視窗。先建立新視窗成功，才關掉原分頁。
    /// 全部參數都是整數，沒有任何字串被拼進腳本。
    public static func detachTab(windowID: Int, tabIndex: Int, frame: CGRect) -> String {
        let l = Int(frame.minX.rounded()), t = Int(frame.minY.rounded())
        let r = Int(frame.maxX.rounded()), b = Int(frame.maxY.rounded())
        return """
        tell application "Safari"
            set srcWin to first window whose id is \(windowID)
            if (count of tabs of srcWin) < 2 then error "只有一個分頁，請直接拖曳視窗" number \(singleTabErrorNumber)
            set theURL to URL of tab \(tabIndex) of srcWin
            if theURL is missing value or theURL is "" then error "這個分頁沒有可轉移的網址" number \(noURLErrorNumber)
            make new document with properties {URL:theURL}
            try
                set bounds of window 1 to {\(l), \(t), \(r), \(b)}
            end try
            close tab \(tabIndex) of (first window whose id is \(windowID))
        end tell
        """
    }

    /// 把分頁放進另一個 Safari 視窗。先在目標視窗開好分頁，才關掉原分頁。
    public static func moveTab(fromWindowID: Int, tabIndex: Int, toWindowID: Int) -> String {
        """
        tell application "Safari"
            set srcWin to first window whose id is \(fromWindowID)
            set dstWin to first window whose id is \(toWindowID)
            set theURL to URL of tab \(tabIndex) of srcWin
            if theURL is missing value or theURL is "" then error "這個分頁沒有可轉移的網址" number \(noURLErrorNumber)
            tell dstWin
                set newTab to make new tab with properties {URL:theURL}
                set current tab to newTab
            end tell
            close tab \(tabIndex) of (first window whose id is \(fromWindowID))
        end tell
        """
    }

    /// 解析 `listWindows` 的輸出。格式不對的行會被略過，不會因為一行壞資料就整個失敗。
    public static func parseWindows(_ output: String) -> [SafariWindow] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 7,
                  let id = Int(parts[0]),
                  let l = Double(parts[1]), let t = Double(parts[2]), let r = Double(parts[3]), let b = Double(parts[4]),
                  let tabs = Int(parts[5]), let current = Int(parts[6]),
                  r > l, b > t
            else { return nil }
            return SafariWindow(id: id, frame: CGRect(x: l, y: t, width: r - l, height: b - t), tabCount: tabs, currentTabIndex: current)
        }
    }

    /// 以 `(frame)` ±`tolerance` 把 CGWindowList 的視窗配對到 Safari 的視窗。
    public static func match(frame: CGRect, in windows: [SafariWindow], tolerance: CGFloat = 4) -> SafariWindow? {
        windows.first { QuartzGeometry.approximatelyEqual($0.frame, frame, tolerance: tolerance) }
    }
}

public enum TabDropPlan: Sendable, Equatable {
    /// 拆成新視窗，放在這個 frame。
    case detach(frame: CGRect)
    /// 放進另一個 Safari 視窗。
    case moveInto(windowID: Int)
    /// 不做任何事，並說明原因。
    case cancel(reason: String)
}

public enum TabDropPlanner {
    /// 標題列與分頁列所佔的高度（點）。放開位置落在別的視窗這個範圍內，就視為「放進那個視窗」。
    public static let tabStripHeight: CGFloat = 100

    /// - Parameters:
    ///   - windows: Safari 的視窗，由前到後。
    ///   - displays: 用來把新視窗限制在螢幕內。
    public static func plan(sourceWindowID: Int, drop: CGPoint, windows: [SafariWindow], displays: [DisplayInfo]) -> TabDropPlan {
        guard let source = windows.first(where: { $0.id == sourceWindowID }) else {
            return .cancel(reason: "找不到來源視窗")
        }
        guard source.tabCount >= 2 else {
            return .cancel(reason: "只有一個分頁，請直接拖曳視窗")
        }

        // 最上層、涵蓋放開位置的視窗。
        if let top = windows.first(where: { $0.frame.contains(drop) }) {
            let inStrip = drop.y < top.frame.minY + tabStripHeight
            if top.id != sourceWindowID, inStrip { return .moveInto(windowID: top.id) }
            if top.id == sourceWindowID, inStrip { return .cancel(reason: "放回原本的分頁列，沒有變動") }
        }

        // 其餘情況：拆成新視窗，放在放開的位置（抓著分頁的樣子：游標在新視窗標題列中央附近）。
        let display = QuartzGeometry.display(containing: drop, in: displays) ?? QuartzGeometry.nearestDisplay(to: drop, in: displays)
        let visible = display?.visibleBounds ?? source.frame
        let size = QuartzGeometry.clamp(size: source.frame.size, toFit: visible.size)
        var origin = CGPoint(x: drop.x - size.width / 2, y: drop.y - 24)
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        return .detach(frame: CGRect(origin: origin, size: size))
    }
}
