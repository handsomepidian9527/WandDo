import CoreGraphics
import Foundation

/// 判定門檻。位移與速度的單位與餵入樣本的座標單位相同（Pad 端使用視圖點）。
public struct FlickConfiguration: Sendable, Equatable {
    /// 回看的樣本時間窗（秒）。
    public var window: TimeInterval = 0.1
    /// 最後一筆樣本距判定時刻的最長間隔（秒）。超過視為筆早已停下，不算快甩。
    public var maxStaleness: TimeInterval = 0.4
    /// 時間窗內至少需要的樣本數。
    public var minimumSamples = 2
    /// 時間窗內的最小淨位移。
    public var minimumDistance: CGFloat = 40
    /// Flick 的最低速度（單位／秒）。
    public var flickSpeed: CGFloat = 600
    /// Cast 的最低速度（單位／秒）。須高於 `flickSpeed`。
    public var castSpeed: CGFloat = 1800
    /// 主軸位移需為副軸的幾倍以上，否則視為斜向、不判定。
    public var axisDominanceRatio: CGFloat = 1.5

    public init() {}
}

public struct FlickResult: Sendable, Equatable {
    public var direction: FlickDirection
    public var action: WindowAction
    /// 時間窗內的平均速度（單位／秒）。
    public var speed: CGFloat
    /// 時間窗內的淨位移。
    public var distance: CGFloat
}

public enum FlickClassifier {

    /// 判定最近 `window` 秒內的動作。
    ///
    /// 判定規則：
    /// 1. 取最後一筆樣本往回 `window` 秒內的樣本，淨位移與平均速度需達門檻。
    /// 2. 主軸需明顯強於副軸。
    /// 3. 速度 ≥ `castSpeed` 且該方向有鄰接顯示器 → `cast`；
    ///    否則速度 ≥ `flickSpeed` → 排版（左／右半屏、最大化、最小化）。
    ///
    /// - Parameters:
    ///   - buffer: 速度緩衝區。
    ///   - now: 判定時刻（與樣本相同的時間基準）。傳 nil 則不檢查陳舊度。
    ///   - castTargets: 各方向的鄰接顯示器。見 `QuartzGeometry.neighborDisplays(of:in:)`。
    public static func classify(
        buffer: VelocityRingBuffer,
        now: TimeInterval? = nil,
        castTargets: [FlickDirection: DisplayID] = [:],
        configuration: FlickConfiguration = FlickConfiguration()
    ) -> FlickResult? {
        guard let last = buffer.last else { return nil }
        if let now, now - last.time > configuration.maxStaleness { return nil }

        let samples = buffer.recentSamples(window: configuration.window)
        guard samples.count >= configuration.minimumSamples,
              let first = samples.first, let end = samples.last
        else { return nil }

        let dt = end.time - first.time
        guard dt > 0.005 else { return nil }  // 時間跨度過短，速度不可靠

        let dx = end.position.x - first.position.x
        let dy = end.position.y - first.position.y
        let distance = hypot(dx, dy)
        guard distance >= configuration.minimumDistance else { return nil }

        let speed = distance / CGFloat(dt)
        guard speed >= configuration.flickSpeed else { return nil }

        let ax = abs(dx), ay = abs(dy)
        let direction: FlickDirection
        if ax >= ay * configuration.axisDominanceRatio {
            direction = dx > 0 ? .right : .left
        } else if ay >= ax * configuration.axisDominanceRatio {
            direction = dy > 0 ? .down : .up
        } else {
            return nil
        }

        let action: WindowAction
        if speed >= configuration.castSpeed, let target = castTargets[direction] {
            action = .cast(toDisplay: target)
        } else {
            switch direction {
            case .left: action = .snapLeft
            case .right: action = .snapRight
            case .up: action = .maximize
            case .down: action = .minimize
            }
        }
        return FlickResult(direction: direction, action: action, speed: speed, distance: distance)
    }
}

/// 一次 Squeeze 手勢期間的取樣與判定。
///
/// 用法：Squeeze `.began` 呼叫 `begin()`；之後每次 Hover／Touch 事件呼叫 `record`；
/// Squeeze `.ended`（或 Hover 因快甩抬筆中斷後）呼叫 `finish`。
public struct FlickTracker: Sendable {
    public var configuration: FlickConfiguration
    private var buffer: VelocityRingBuffer
    public private(set) var isTracking = false

    public init(configuration: FlickConfiguration = FlickConfiguration(), capacity: Int = 64) {
        self.configuration = configuration
        self.buffer = VelocityRingBuffer(capacity: capacity)
    }

    public mutating func begin() {
        buffer.removeAll()
        isTracking = true
    }

    public mutating func record(_ sample: VelocitySample) {
        guard isTracking else { return }
        buffer.append(sample)
    }

    /// 不結束追蹤，只看目前緩衝區是否已構成 Flick／Cast。
    /// 給「點一下鎖定」模式使用：抓住視窗之後，一旦快甩就立刻觸發，不需要持續捏著。
    public func peek(
        now: TimeInterval? = nil,
        castTargets: [FlickDirection: DisplayID] = [:]
    ) -> FlickResult? {
        guard isTracking else { return nil }
        return FlickClassifier.classify(buffer: buffer, now: now, castTargets: castTargets, configuration: configuration)
    }

    /// 結束追蹤並判定。
    public mutating func finish(
        now: TimeInterval? = nil,
        castTargets: [FlickDirection: DisplayID] = [:]
    ) -> FlickResult? {
        defer {
            buffer.removeAll()
            isTracking = false
        }
        guard isTracking else { return nil }
        return FlickClassifier.classify(
            buffer: buffer, now: now, castTargets: castTargets, configuration: configuration
        )
    }

    public mutating func cancel() {
        buffer.removeAll()
        isTracking = false
    }
}
