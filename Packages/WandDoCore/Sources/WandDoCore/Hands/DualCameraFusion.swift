import CoreGraphics
import Foundation

public enum CameraSource: String, Codable, Sendable, Equatable {
    case mac
    case pad
}

/// Mac 鏡頭與 iPad 鏡頭的融合：任何時候只有一端負責驅動光球，挑信心度較高（或沒有被遮蔽）的那一端，
/// 並用防抖門檻避免兩端來回跳動，切換時用短暫的位置混合讓光球平滑接管。
public struct DualCameraFusion: Sendable {
    public struct Configuration: Sendable, Equatable {
        /// 另一端的信心度要比目前這端高出多少，才有資格接管。
        public var switchMargin: Float = 0.15
        /// 另一端必須「持續」領先這麼久才切換。
        public var dwell: TimeInterval = 0.3
        /// 切換之後至少維持這麼久才允許再次切換。
        public var minimumHold: TimeInterval = 0.6
        /// 超過這麼久沒有新資料，視為這一端看不到手（被遮蔽或離開畫面）。
        public var staleTimeout: TimeInterval = 0.25
        /// 切換時位置從舊光球位置混合到新位置的時間。
        public var blendDuration: TimeInterval = 0.25
        /// 雙手模式：先比「看到幾隻可用的手」，再比信心度。
        /// 目前這端已經有穩定的兩隻手時，另一端不會只因為主手信心略高就接管（那端可能只看到一隻）。
        /// 兩隻手永遠取自同一個鏡頭，不混用兩個未校正鏡頭的座標。
        public var preferTwoHands = false

        public init() {}
    }

    public struct Reading: Sendable, Equatable {
        public var selection: HandSelection
        public var time: TimeInterval

        public init(selection: HandSelection, time: TimeInterval) {
            self.selection = selection
            self.time = time
        }
    }

    public struct Output: Sendable, Equatable {
        public var selection: HandSelection
        /// 目前負責驅動光球的鏡頭。nil 代表兩端都沒看到手。
        public var source: CameraSource?
    }

    public var configuration: Configuration
    public private(set) var activeSource: CameraSource?

    private var challengerSince: TimeInterval?
    private var lastSwitch: TimeInterval = -.infinity
    private var lastOutput: HandObservation?
    private var blendStart: TimeInterval?
    private var blendOffset: (point: CGSize, pinch: CGSize, palm: CGSize)?

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    public mutating func update(mac: Reading?, pad: Reading?, now: TimeInterval) -> Output {
        func score(_ r: Reading?) -> Float? {
            guard let r, now - r.time <= configuration.staleTimeout else { return nil }
            if let p = r.selection.primary { return p.confidence }
            // 雙手模式下，主手暫時被遮住、副手還在：這端仍算「看得到手」，不要立刻被另一端搶走。
            if configuration.preferTwoHands, r.selection.secondary != nil { return 0 }
            return nil
        }
        func completeness(_ r: Reading?) -> Int {
            guard configuration.preferTwoHands, let r else { return 1 }
            return r.selection.count
        }
        let macScore = score(mac), padScore = score(pad)

        func reading(_ s: CameraSource) -> Reading? { s == .mac ? mac : pad }
        func scoreOf(_ s: CameraSource) -> Float? { s == .mac ? macScore : padScore }

        // 兩端都沒有手
        if macScore == nil && padScore == nil {
            challengerSince = nil
            lastOutput = nil
            return Output(selection: .none, source: nil)
        }

        if let current = activeSource, let currentScore = scoreOf(current) {
            // 目前這端還看得到手：只有另一端「明顯且持續」更好才切換。
            let other: CameraSource = current == .mac ? .pad : .mac
            let currentHands = completeness(reading(current)), otherHands = completeness(reading(other))
            if let otherScore = scoreOf(other),
               otherHands > currentHands || (otherHands == currentHands && otherScore > currentScore + configuration.switchMargin) {
                if challengerSince == nil { challengerSince = now }
                if let since = challengerSince, now - since >= configuration.dwell, now - lastSwitch >= configuration.minimumHold {
                    switchTo(other, now: now, newReading: reading(other))
                }
            } else {
                challengerSince = nil
            }
        } else {
            // 目前這端看不到手（被遮蔽或離開畫面）：另一端有手就立刻接管。
            let next: CameraSource = (macScore ?? -1) >= (padScore ?? -1) ? .mac : .pad
            let target = scoreOf(next) != nil ? next : (next == .mac ? .pad : .mac)
            switchTo(target, now: now, newReading: reading(target))
        }

        guard let source = activeSource, var selection = reading(source)?.selection else {
            return Output(selection: .none, source: activeSource)
        }
        guard var primary = selection.primary else {
            return Output(selection: configuration.preferTwoHands ? selection : .none, source: source)
        }

        // 切換後短暫混合，避免光球瞬間跳位。
        if let start = blendStart, let offset = blendOffset {
            let t = min(max((now - start) / configuration.blendDuration, 0), 1)
            if t >= 1 {
                blendStart = nil
                blendOffset = nil
            } else {
                let k = CGFloat(1 - t)
                primary.pointTip.x += offset.point.width * k; primary.pointTip.y += offset.point.height * k
                primary.pinchPoint.x += offset.pinch.width * k; primary.pinchPoint.y += offset.pinch.height * k
                primary.palmCenter.x += offset.palm.width * k; primary.palmCenter.y += offset.palm.height * k
            }
        }
        selection.primary = primary
        lastOutput = primary
        return Output(selection: selection, source: source)
    }

    private mutating func switchTo(_ source: CameraSource, now: TimeInterval, newReading: Reading?) {
        guard source != activeSource else { return }
        if let previous = lastOutput, let new = newReading?.selection.primary {
            blendOffset = (
                CGSize(width: previous.pointTip.x - new.pointTip.x, height: previous.pointTip.y - new.pointTip.y),
                CGSize(width: previous.pinchPoint.x - new.pinchPoint.x, height: previous.pinchPoint.y - new.pinchPoint.y),
                CGSize(width: previous.palmCenter.x - new.palmCenter.x, height: previous.palmCenter.y - new.palmCenter.y)
            )
            blendStart = now
        } else {
            blendOffset = nil
            blendStart = nil
        }
        activeSource = source
        lastSwitch = now
        challengerSince = nil
    }
}
