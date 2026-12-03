import CoreGraphics
import Foundation

public struct VelocitySample: Sendable, Equatable {
    /// 單調遞增的時間戳（秒），例如 `UITouch.timestamp`。
    public var time: TimeInterval
    public var position: CGPoint

    public init(time: TimeInterval, position: CGPoint) {
        self.time = time
        self.position = position
    }
}

/// 固定容量的環形緩衝區。寫滿後覆寫最舊的樣本，不配置新記憶體。
public struct VelocityRingBuffer: Sendable {
    public let capacity: Int
    private var storage: [VelocitySample]
    private var head = 0   // 下一個寫入位置
    private(set) public var count = 0

    public init(capacity: Int = 64) {
        precondition(capacity > 0, "capacity 必須大於 0")
        self.capacity = capacity
        self.storage = Array(repeating: VelocitySample(time: 0, position: .zero), count: capacity)
    }

    public var isEmpty: Bool { count == 0 }

    /// 最新一筆樣本。
    public var last: VelocitySample? {
        isEmpty ? nil : storage[(head - 1 + capacity) % capacity]
    }

    /// 時間倒退（或相同）的樣本會被丟棄，確保緩衝區內時間單調遞增。
    public mutating func append(_ sample: VelocitySample) {
        if let last, sample.time <= last.time { return }
        storage[head] = sample
        head = (head + 1) % capacity
        count = min(count + 1, capacity)
    }

    public mutating func removeAll() {
        head = 0
        count = 0
    }

    /// 由舊到新的樣本。
    public var allSamples: [VelocitySample] {
        let start = (head - count + capacity) % capacity
        return (0..<count).map { storage[(start + $0) % capacity] }
    }

    /// 以「最後一筆樣本」為終點，往回取 `window` 秒內的樣本（由舊到新）。
    ///
    /// 錨定在最後一筆樣本而不是呼叫當下的時間：快甩抬筆後 Hover 會中斷，
    /// Squeeze 結束事件通常晚於最後一筆 Hover 樣本，錨定當下時間會讓視窗變空。
    public func recentSamples(window: TimeInterval) -> [VelocitySample] {
        guard let last else { return [] }
        let cutoff = last.time - window
        return allSamples.filter { $0.time >= cutoff }
    }
}
