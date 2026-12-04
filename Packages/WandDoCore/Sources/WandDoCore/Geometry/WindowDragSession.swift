import CoreGraphics
import Foundation

/// 抓住視窗後的拖曳換算：記住「指標相對於視窗左上角的位置」，之後視窗跟著指標移動。
public struct WindowDragSession: Sendable, Equatable {
    public let size: CGSize
    public let startFrame: CGRect
    /// 抓取點相對於視窗原點的偏移。
    public let grabOffset: CGSize

    /// - Parameter grabPoint: 抓取當下的指標位置（Quartz）。落在視窗外時夾到視窗內，避免視窗瞬間跳走。
    public init(windowFrame: CGRect, grabPoint: CGPoint) {
        startFrame = windowFrame
        size = windowFrame.size
        let x = min(max(grabPoint.x, windowFrame.minX), windowFrame.maxX)
        let y = min(max(grabPoint.y, windowFrame.minY), windowFrame.maxY)
        grabOffset = CGSize(width: x - windowFrame.minX, height: y - windowFrame.minY)
    }

    /// 指標在 `pointer` 時，視窗原點該在哪裡。
    public func origin(for pointer: CGPoint) -> CGPoint {
        CGPoint(x: pointer.x - grabOffset.width, y: pointer.y - grabOffset.height)
    }

    public func frame(for pointer: CGPoint) -> CGRect {
        CGRect(origin: origin(for: pointer), size: size)
    }
}

/// 簡單的節流：兩次放行之間至少間隔 `minInterval` 秒。
public struct RateLimiter: Sendable, Equatable {
    public var minInterval: TimeInterval
    private var last: TimeInterval?

    /// - Parameter hertz: 每秒最多放行幾次。
    public init(hertz: Double) {
        minInterval = hertz > 0 ? 1 / hertz : 0
    }

    public mutating func shouldFire(at time: TimeInterval) -> Bool {
        if let last, time - last < minInterval { return false }
        last = time
        return true
    }

    public mutating func reset() {
        last = nil
    }
}
