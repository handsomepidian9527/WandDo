import CoreGraphics
import Foundation

/// 指標死區：手幾乎靜止時的微小抖動不會讓指標動。
///
/// 和「把平滑加重」不同：平滑會讓所有移動都變慢；死區只吞掉半徑以內的微動，
/// 一旦移出死區，指標就連續地跟上（沒有跳動），所以快速移動的跟手度不受影響。
public struct PointerStabilizer: Sendable, Equatable {
    /// 死區半徑（Quartz 點）。
    public var radius: CGFloat
    private var anchor: CGPoint?

    public init(radius: CGFloat = 2.5) {
        self.radius = radius
    }

    public mutating func reset() {
        anchor = nil
    }

    public mutating func apply(_ point: CGPoint) -> CGPoint {
        guard radius > 0, let a = anchor else {
            anchor = point
            return point
        }
        let dx = point.x - a.x, dy = point.y - a.y
        let distance = hypot(dx, dy)
        if distance <= radius { return a }
        // 超出死區：只走「超出的那一段」，輸出連續，不會突然跳一個半徑。
        let k = (distance - radius) / distance
        let moved = CGPoint(x: a.x + dx * k, y: a.y + dy * k)
        anchor = moved
        return moved
    }
}
