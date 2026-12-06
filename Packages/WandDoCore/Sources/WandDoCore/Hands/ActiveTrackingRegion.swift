import CoreGraphics
import Foundation

/// 鏡頭畫面中「要追蹤」的範圍。四邊各有一條可調的忽略邊界，邊界外的手一律忽略：
/// 不會喚醒光球，也不會觸發任何手勢。預設忽略畫面下方 25%（鍵盤與打字的手）。
///
/// 座標是使用者視角空間（原點左上、x 向使用者的右手邊增加）。
public struct ActiveTrackingRegion: Codable, Sendable, Equatable {
    /// 各邊忽略的比例（0...0.9）。
    public var top: Double
    public var bottom: Double
    public var left: Double
    public var right: Double

    /// 至少要留下這麼大的有效範圍（寬、高各佔畫面的比例），避免把整個畫面都忽略掉。
    public static let minimumActiveSize = 0.1

    public static let `default` = ActiveTrackingRegion(top: 0, bottom: 0.25, left: 0, right: 0)
    public static let full = ActiveTrackingRegion(top: 0, bottom: 0, left: 0, right: 0)

    public init(top: Double = 0, bottom: Double = 0.25, left: Double = 0, right: Double = 0) {
        self.top = top
        self.bottom = bottom
        self.left = left
        self.right = right
        self = clamped()
    }

    /// 有效範圍（使用者視角空間）。
    public var activeRect: CGRect {
        CGRect(x: left, y: top, width: 1 - left - right, height: 1 - top - bottom)
    }

    /// 該點是否在忽略區內。恰好在邊界上視為有效。
    public func isIgnored(_ point: CGPoint) -> Bool {
        !activeRect.contains(point) && !onBoundary(point)
    }

    private func onBoundary(_ p: CGPoint) -> Bool {
        let r = activeRect
        let inX = p.x >= r.minX - 1e-9 && p.x <= r.maxX + 1e-9
        let inY = p.y >= r.minY - 1e-9 && p.y <= r.maxY + 1e-9
        return inX && inY
    }

    /// 這隻手是否應該被忽略：手掌中心或瞄準點任何一個落在忽略區就忽略。
    public func isIgnored(_ hand: HandObservation) -> Bool {
        isIgnored(hand.palmCenter) || isIgnored(hand.pointTip) || isIgnored(hand.pinchPoint)
    }

    public enum Edge: String, Sendable, Equatable {
        case top, bottom, left, right
    }

    /// 已經在追蹤中的手，手掌要超出邊界這麼多才放掉（遲滯）。
    public static let trackedMargin = 0.04

    /// 判斷一隻手為什麼被忽略；沒有被忽略時回傳 nil。
    ///
    /// - 新出現的手：手掌、指尖、捏合點都要在有效範圍內（與 `isIgnored(_:)` 相同），維持打字防誤觸。
    /// - 已經在追蹤的手（`tracked`）：只看手掌，而且要超出邊界 `trackedMargin` 才放掉。
    ///   這樣捏合或指尖往下時，不會因為一根手指碰到邊界就整隻手消失。
    public func ignoredEdge(of hand: HandObservation, tracked: Bool) -> Edge? {
        if tracked {
            let m = Self.trackedMargin
            return edge(of: hand.palmCenter, rect: activeRect.insetBy(dx: -m, dy: -m))
        }
        for point in [hand.palmCenter, hand.pointTip, hand.pinchPoint] where isIgnored(point) {
            return edge(of: point, rect: activeRect)
        }
        return nil
    }

    private func edge(of p: CGPoint, rect r: CGRect) -> Edge? {
        let e = 1e-9
        if p.y > r.maxY + e { return .bottom }
        if p.y < r.minY - e { return .top }
        if p.x < r.minX - e { return .left }
        if p.x > r.maxX + e { return .right }
        return nil
    }

    /// 把各邊限制在合法範圍，並確保剩下的有效範圍不小於 `minimumActiveSize`。
    public func clamped() -> ActiveTrackingRegion {
        func c(_ v: Double) -> Double { min(max(v.isFinite ? v : 0, 0), 0.9) }
        var r = self
        r.top = c(top); r.bottom = c(bottom); r.left = c(left); r.right = c(right)
        let minSize = Self.minimumActiveSize
        if 1 - r.left - r.right < minSize {
            let excess = minSize - (1 - r.left - r.right)
            r.left = max(0, r.left - excess / 2)
            r.right = max(0, r.right - excess / 2)
        }
        if 1 - r.top - r.bottom < minSize {
            let excess = minSize - (1 - r.top - r.bottom)
            r.top = max(0, r.top - excess / 2)
            r.bottom = max(0, r.bottom - excess / 2)
        }
        return r
    }

    /// 以有效範圍的中心縮放後的矩形。手只要在這個矩形裡移動，就能掃過整個螢幕。
    /// - Parameter reach: 0.3...1。1 代表使用整個有效範圍。
    public func mappingRegion(reach: Double) -> CGRect {
        let r = activeRect
        let f = min(max(reach, 0.3), 1)
        let w = r.width * f, h = r.height * f
        return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
    }
}
