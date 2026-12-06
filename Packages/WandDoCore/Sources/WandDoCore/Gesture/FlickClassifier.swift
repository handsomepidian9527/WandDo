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
    /// 直線度下限（淨位移 ÷ 路徑長）。0 代表不檢查。
    /// 快揮是一筆乾淨的直線；手在拖曳時的彎彎曲曲、抖動來回，路徑會比淨位移長很多，不該被當成快揮。
    public var minimumStraightness: CGFloat = 0
    /// 揮動之前必須「先靜止」多久。0 代表不檢查。
    /// 把視窗慢慢拖過整個螢幕，最後 100 ms 的速度也可能超過門檻；真正的快揮是「停住 → 一揮」，
    /// 所以要求揮動前的這段時間速度很低，持續的移動就不會被誤判。
    public var restBeforeDuration: TimeInterval = 0
    /// 「靜止」的速度上限，是 `flickSpeed` 的幾分之幾。
    public var restSpeedFraction: CGFloat = 0.3

    public init() {}

    /// 速度門檻乘上 `factor` 的版本，用來預覽「再快一點就會執行什麼」。
    public func scaled(speedBy factor: CGFloat) -> FlickConfiguration {
        var c = self
        c.flickSpeed *= factor
        c.castSpeed *= factor
        return c
    }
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

    /// 揮動之前「先停住」的檢查。
    ///
    /// 看的是**比最後這一段（揮動窗口外加 0.1 秒緩衝）更早**的一段時間：真正的快揮是「停住 → 一揮」，
    /// 所以那段時間手幾乎沒動；持續的拖曳在那段時間速度還是很高。
    /// 不直接看揮動窗口的前一刻，因為快揮自己的加速階段會落在那裡，會把正常的快揮擋掉。
    ///
    /// 以「淨位移 ÷ 時間」判斷而不是路徑長，靜止時的微小抖動來回抵銷，不會被當成移動。
    /// 該區間內樣本不足（剛開始記錄）時回傳 false：寧可不動，也不要突然搬視窗。
    static func isAtRest(endingAt lastTime: TimeInterval, buffer: VelocityRingBuffer, configuration: FlickConfiguration) -> Bool {
        let restEnd = lastTime - (configuration.window + 0.1)
        let restStart = restEnd - configuration.restBeforeDuration
        let rest = buffer.allSamples.filter { $0.time >= restStart && $0.time <= restEnd }
        guard rest.count >= 2, let first = rest.first, let last = rest.last, last.time - first.time > 0.02 else { return false }
        let net = hypot(last.position.x - first.position.x, last.position.y - first.position.y)
        let speed = net / CGFloat(last.time - first.time)
        return speed <= configuration.flickSpeed * configuration.restSpeedFraction
    }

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

        // 乾淨的直線：路徑長不能比淨位移長太多。
        if configuration.minimumStraightness > 0 {
            var path: CGFloat = 0
            for (a, b) in zip(samples, samples.dropFirst()) {
                path += hypot(b.position.x - a.position.x, b.position.y - a.position.y)
            }
            guard path > 0, distance / path >= configuration.minimumStraightness else { return nil }
        }

        // 揮動之前要先停住：持續的移動不是快揮。
        if configuration.restBeforeDuration > 0 {
            guard isAtRest(endingAt: end.time, buffer: buffer, configuration: configuration) else { return nil }
        }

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
    /// - Parameter speedScale: 把速度門檻乘上這個倍率。傳 0.55 之類的值，就能預覽「再快一點會執行什麼」。
    public func peek(
        now: TimeInterval? = nil,
        castTargets: [FlickDirection: DisplayID] = [:],
        speedScale: CGFloat = 1
    ) -> FlickResult? {
        guard isTracking else { return nil }
        return FlickClassifier.classify(
            buffer: buffer, now: now, castTargets: castTargets,
            configuration: speedScale == 1 ? configuration : configuration.scaled(speedBy: speedScale))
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
