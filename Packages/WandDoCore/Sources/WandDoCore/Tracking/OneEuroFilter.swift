import CoreGraphics
import Foundation

/// One-Euro 濾波器（Casiez 等人，CHI 2012）：慢速移動時強力平滑（消除手抖），快速移動時幾乎不延遲。
///
/// - `minCutoff`：靜止時的截止頻率（Hz）。越小越穩、越慢跟上。
/// - `beta`：速度對截止頻率的影響。越大，快速移動時越跟手。
/// - 以正規化座標（0...1）為單位時，`beta` 需要比用像素時大很多。
public struct OneEuroFilter: Sendable, Equatable {
    public var minCutoff: Double
    public var beta: Double
    public var derivativeCutoff: Double

    private var lastValue: Double?
    private var lastRaw: Double = 0
    private var lastDerivative: Double = 0
    private var lastTime: TimeInterval = 0

    public init(minCutoff: Double = 1.2, beta: Double = 24, derivativeCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.derivativeCutoff = derivativeCutoff
    }

    public mutating func reset() {
        lastValue = nil
        lastDerivative = 0
    }

    /// - Parameters:
    ///   - value: 原始量測值。
    ///   - time: 單調遞增的時間戳（秒）。
    public mutating func filter(_ value: Double, at time: TimeInterval) -> Double {
        guard let previous = lastValue else {
            lastValue = value
            lastRaw = value
            lastTime = time
            lastDerivative = 0
            return value
        }
        // 避免 dt 為 0 或極小造成除以零；也限制過大的間隔（例如追蹤中斷後重新出現）。
        let dt = min(max(time - lastTime, 1.0 / 240), 0.25)
        let rawDerivative = (value - lastRaw) / dt
        let derivative = Self.lowPass(rawDerivative, previous: lastDerivative, alpha: Self.alpha(cutoff: derivativeCutoff, dt: dt))
        let cutoff = minCutoff + beta * abs(derivative)
        let smoothed = Self.lowPass(value, previous: previous, alpha: Self.alpha(cutoff: cutoff, dt: dt))

        lastValue = smoothed
        lastRaw = value
        lastDerivative = derivative
        lastTime = time
        return smoothed
    }

    private static func alpha(cutoff: Double, dt: Double) -> Double {
        let tau = 1 / (2 * Double.pi * cutoff)
        return 1 / (1 + tau / dt)
    }

    private static func lowPass(_ value: Double, previous: Double, alpha: Double) -> Double {
        alpha * value + (1 - alpha) * previous
    }
}

/// 兩軸各自濾波。
public struct OneEuroFilter2D: Sendable, Equatable {
    private var x: OneEuroFilter
    private var y: OneEuroFilter

    public init(minCutoff: Double = 1.2, beta: Double = 24, derivativeCutoff: Double = 1.0) {
        x = OneEuroFilter(minCutoff: minCutoff, beta: beta, derivativeCutoff: derivativeCutoff)
        y = x
    }

    public var minCutoff: Double {
        get { x.minCutoff }
        set { x.minCutoff = newValue; y.minCutoff = newValue }
    }

    public var beta: Double {
        get { x.beta }
        set { x.beta = newValue; y.beta = newValue }
    }

    public mutating func reset() {
        x.reset()
        y.reset()
    }

    public mutating func filter(_ point: CGPoint, at time: TimeInterval) -> CGPoint {
        CGPoint(x: x.filter(Double(point.x), at: time), y: y.filter(Double(point.y), at: time))
    }
}
