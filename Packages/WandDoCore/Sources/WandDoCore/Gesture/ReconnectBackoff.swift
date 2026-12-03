import Foundation

/// 指數退避：1s、2s、4s、8s…直到上限，並加入抖動避免多台裝置同時狂連。
public struct ReconnectBackoff: Sendable, Equatable {
    public var baseDelay: TimeInterval
    public var maxDelay: TimeInterval
    public var multiplier: Double
    /// 抖動比例。0.2 代表實際延遲在計算值的 ±20% 之間。
    public var jitter: Double
    public private(set) var attempt = 0

    public init(baseDelay: TimeInterval = 1, maxDelay: TimeInterval = 15, multiplier: Double = 2, jitter: Double = 0.2) {
        self.baseDelay = baseDelay
        self.maxDelay = maxDelay
        self.multiplier = multiplier
        self.jitter = jitter
    }

    /// 取得下一次重試前要等的秒數，並把嘗試次數加一。
    /// - Parameter random: 0..<1 的亂數；測試時可固定。0.5 代表不加抖動。
    public mutating func nextDelay(random: Double = Double.random(in: 0..<1)) -> TimeInterval {
        let raw = min(baseDelay * pow(multiplier, Double(attempt)), maxDelay)
        attempt += 1
        let factor = 1 + jitter * (2 * min(max(random, 0), 1) - 1)
        return min(raw * factor, maxDelay)
    }

    /// 連線穩定後呼叫，下次從頭開始退避。
    public mutating func reset() {
        attempt = 0
    }
}
