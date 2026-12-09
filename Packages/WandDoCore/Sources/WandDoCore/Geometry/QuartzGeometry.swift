import CoreGraphics
import Foundation

/// 快甩方向。以螢幕視角為準：`up` 是 Quartz y 變小的方向。
public enum FlickDirection: String, Sendable, Codable, CaseIterable, Equatable, Hashable {
    case left, right, up, down
}

/// 一次跨螢幕／排版移動的 AX 操作序列。
///
/// 序列固定為 `Size → Position → Size`：
/// 第一次 Size 先縮到不超過目標螢幕，避免 Position 被來源螢幕鉗制；
/// 最後再 Size 一次，補回移動過程中可能被系統改掉的尺寸。
public struct WindowMovePlan: Sendable, Equatable {
    public enum Step: Sendable, Equatable {
        case setSize(CGSize)
        case setPosition(CGPoint)
    }

    public let steps: [Step]
    /// 完成後視窗的預期 frame。
    public let finalFrame: CGRect

    /// - Parameters:
    ///   - desiredFrame: 想要的最終 frame（Quartz 座標）。
    ///   - targetBounds: 目標螢幕可用區域（Quartz 座標）。
    public init(desiredFrame: CGRect, targetBounds: CGRect) {
        let size = QuartzGeometry.clamp(size: desiredFrame.size, toFit: targetBounds.size)
        let maxX = targetBounds.maxX - size.width
        let maxY = targetBounds.maxY - size.height
        let origin = CGPoint(
            x: min(max(desiredFrame.origin.x, targetBounds.minX), maxX),
            y: min(max(desiredFrame.origin.y, targetBounds.minY), maxY)
        )
        self.finalFrame = CGRect(origin: origin, size: size)
        self.steps = [.setSize(size), .setPosition(origin), .setSize(size)]
    }
}

/// 全部使用 Quartz 全域左上角點座標。AppKit 座標只會在邊界轉換一次。
public enum QuartzGeometry {

    // MARK: AppKit ⇄ Quartz

    /// `quartzY = primaryHeight - (appKitY + height)`。
    /// - Parameter primaryHeight: 主螢幕（`NSScreen.screens[0]`）的 frame 高度。
    public static func quartzRect(fromAppKit rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.minX,
            y: primaryHeight - (rect.minY + rect.height),
            width: rect.width,
            height: rect.height
        )
    }

    /// `quartzRect(fromAppKit:)` 的反運算（公式對稱）。
    public static func appKitRect(fromQuartz rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        quartzRect(fromAppKit: rect, primaryHeight: primaryHeight)
    }

    public static func quartzPoint(fromAppKit point: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    public static func appKitPoint(fromQuartz point: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        quartzPoint(fromAppKit: point, primaryHeight: primaryHeight)
    }

    // MARK: 顯示器查詢

    public static func unionBounds(of displays: [DisplayInfo]) -> CGRect? {
        displays.map(\.bounds).reduce(nil) { partial, rect in
            partial.map { $0.union(rect) } ?? rect
        }
    }

    /// 包含該點的顯示器。邊界採左閉右開，避免相鄰螢幕重複命中。
    public static func display(containing point: CGPoint, in displays: [DisplayInfo]) -> DisplayInfo? {
        displays.first { $0.bounds.contains(point) }
    }

    /// 包含該點的顯示器；點在所有螢幕之外時取距離最近者。
    public static func nearestDisplay(to point: CGPoint, in displays: [DisplayInfo]) -> DisplayInfo? {
        if let hit = display(containing: point, in: displays) { return hit }
        return displays.min { distance(from: point, to: $0.bounds) < distance(from: point, to: $1.bounds) }
    }

    /// 與 `rect` 重疊面積最大的顯示器。
    public static func display(mostlyContaining rect: CGRect, in displays: [DisplayInfo]) -> DisplayInfo? {
        let best = displays
            .map { ($0, $0.bounds.intersection(rect)) }
            .filter { !$0.1.isNull }
            .max { $0.1.width * $0.1.height < $1.1.width * $1.1.height }
        return best?.0 ?? nearestDisplay(to: CGPoint(x: rect.midX, y: rect.midY), in: displays)
    }

    /// 每個方向上最近的鄰接顯示器，用於 Cast 目標判定。
    /// 以中心點相對位移的主軸決定方向，同方向取中心距離最近者。
    public static func neighborDisplays(of displayID: DisplayID, in displays: [DisplayInfo]) -> [FlickDirection: DisplayID] {
        guard let source = displays.first(where: { $0.id == displayID }) else { return [:] }
        let sc = CGPoint(x: source.bounds.midX, y: source.bounds.midY)
        var best: [FlickDirection: (id: DisplayID, distance: CGFloat)] = [:]
        for other in displays where other.id != displayID {
            let dx = other.bounds.midX - sc.x
            let dy = other.bounds.midY - sc.y
            let direction: FlickDirection = abs(dx) >= abs(dy)
                ? (dx >= 0 ? .right : .left)
                : (dy >= 0 ? .down : .up)
            let d = hypot(dx, dy)
            if best[direction].map({ d < $0.distance }) ?? true {
                best[direction] = (other.id, d)
            }
        }
        return best.mapValues(\.id)
    }

    /// A release near a display edge, with the exact frame to preview and apply.
    public struct EdgeTarget: Sendable, Equatable {
        public let action: WindowAction
        public let frame: CGRect?
    }

    public static func edgeTarget(at point: CGPoint, displays: [DisplayInfo], zone: CGFloat = 32) -> EdgeTarget? {
        guard zone > 0, let display = display(containing: point, in: displays) else { return nil }
        let bounds = display.bounds
        let candidates: [(FlickDirection, CGFloat)] = [
            (.left, point.x - bounds.minX), (.right, bounds.maxX - point.x),
            (.up, point.y - bounds.minY)
        ]
        guard let edge = candidates.filter({ $0.1 >= 0 && $0.1 <= zone }).min(by: { $0.1 < $1.1 })?.0 else { return nil }
        // Only an actually touching display that overlaps this point opens a crossing.
        let adjacent = displays.first { other in
            guard other.id != display.id else { return false }
            let r = other.bounds
            switch edge {
            case .left: return abs(r.maxX - bounds.minX) <= 1 && point.y >= r.minY && point.y < r.maxY
            case .right: return abs(r.minX - bounds.maxX) <= 1 && point.y >= r.minY && point.y < r.maxY
            case .up: return abs(r.maxY - bounds.minY) <= 1 && point.x >= r.minX && point.x < r.maxX
            case .down: return false
            }
        }
        if let adjacent { return EdgeTarget(action: .cast(toDisplay: adjacent.id), frame: nil) }
        let action: WindowAction = edge == .left ? .snapLeft : edge == .right ? .snapRight : .maximize
        return EdgeTarget(action: action, frame: snapFrame(for: action, in: display.visibleBounds))
    }

    /// 把指標限制在「真正存在的螢幕」內。
    ///
    /// 手的位置是映射到所有螢幕的外接矩形，但螢幕排列不一定是矩形（例如副螢幕比主螢幕矮），
    /// 空白處不屬於任何螢幕，視窗被拖到那裡會消失在畫面外。這裡把落在空白處的點，
    /// 移到最近那塊螢幕的邊緣內。已在某個螢幕內的點原樣回傳，所以連續拖過兩塊螢幕的交界不受影響。
    public static func clamp(_ point: CGPoint, to displays: [DisplayInfo]) -> CGPoint {
        guard !displays.isEmpty else { return point }
        if displays.contains(where: { $0.bounds.contains(point) }) { return point }
        guard let nearest = nearestDisplay(to: point, in: displays) else { return point }
        let r = nearest.bounds
        // 右、下邊界在 Quartz 是開區間，往內縮 1 點才算在螢幕內。
        return CGPoint(
            x: min(max(point.x, r.minX), r.maxX - 1),
            y: min(max(point.y, r.minY), r.maxY - 1)
        )
    }

    private static func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return hypot(dx, dy)
    }

    // MARK: 尺寸與排版

    /// 各維度縮到不超過 `limit`，不放大。
    public static func clamp(size: CGSize, toFit limit: CGSize) -> CGSize {
        CGSize(width: min(size.width, limit.width), height: min(size.height, limit.height))
    }

    /// 排版動作的目標 frame。`minimize` 沒有 frame（改用 AX 最小化屬性），回傳 nil。
    public static func snapFrame(for action: WindowAction, in visibleBounds: CGRect) -> CGRect? {
        switch action {
        case .snapLeft:
            return CGRect(x: visibleBounds.minX, y: visibleBounds.minY,
                          width: visibleBounds.width / 2, height: visibleBounds.height)
        case .snapRight:
            return CGRect(x: visibleBounds.midX, y: visibleBounds.minY,
                          width: visibleBounds.width / 2, height: visibleBounds.height)
        case .maximize:
            return visibleBounds
        case .minimize, .cast:
            return nil
        }
    }

    /// 拋到另一個螢幕：尺寸縮到放得下，並置中於目標可用區域。
    public static func castFrame(for windowFrame: CGRect, to targetVisibleBounds: CGRect) -> CGRect {
        let size = clamp(size: windowFrame.size, toFit: targetVisibleBounds.size)
        return CGRect(
            x: targetVisibleBounds.midX - size.width / 2,
            y: targetVisibleBounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    // MARK: 容差比對

    public static func approximatelyEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 2) -> Bool {
        abs(a.origin.x - b.origin.x) <= tolerance
            && abs(a.origin.y - b.origin.y) <= tolerance
            && abs(a.width - b.width) <= tolerance
            && abs(a.height - b.height) <= tolerance
    }
}

// MARK: - CGWindowList ⇄ AX 視窗配對（純邏輯）

/// `CGWindowListCopyWindowInfo` 的一筆結果（已依 z-order 由前到後排序）。
public struct CGWindowEntry: Sendable, Equatable {
    public var id: WindowID
    public var pid: Int32
    public var frame: CGRect

    public init(id: WindowID, pid: Int32, frame: CGRect) {
        self.id = id
        self.pid = pid
        self.frame = frame
    }
}

/// 某個 App 的 AX 標準視窗（`kAXStandardWindowSubrole`）。`index` 為呼叫端陣列索引。
public struct AXWindowEntry: Sendable, Equatable {
    public var index: Int
    public var pid: Int32
    public var frame: CGRect

    public init(index: Int, pid: Int32, frame: CGRect) {
        self.index = index
        self.pid = pid
        self.frame = frame
    }
}

public enum WindowMatcher {
    /// 以 `(position, size)` ±`tolerance` 與同 PID 順序配對。
    ///
    /// 每個 AX 視窗最多配對一次；frame 完全相同的視窗依順序一對一消耗，
    /// 因此重疊的同尺寸視窗仍能正確對應。
    /// - Returns: `CGWindowID → AXWindowEntry.index`。找不到配對的視窗不會出現在結果中。
    public static func match(
        cgWindows: [CGWindowEntry],
        axWindows: [AXWindowEntry],
        tolerance: CGFloat = 2
    ) -> [WindowID: Int] {
        var remaining = Dictionary(grouping: axWindows, by: \.pid)
        var result: [WindowID: Int] = [:]
        for cg in cgWindows {
            guard var candidates = remaining[cg.pid],
                  let hit = candidates.firstIndex(where: {
                      QuartzGeometry.approximatelyEqual($0.frame, cg.frame, tolerance: tolerance)
                  })
            else { continue }
            result[cg.id] = candidates[hit].index
            candidates.remove(at: hit)
            remaining[cg.pid] = candidates
        }
        return result
    }
}
