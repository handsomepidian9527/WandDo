import CoreGraphics
import Foundation

/// ③ 雙手直接拉開／合攏，外撥散開。不需要先抓住視窗。
///
/// - 雙手都握拳或捏合（先後不拘），由內往外拉開＝放大，由外往內合攏＝縮小；縮放的是 App 選好的目標視窗。
///   放開任一手＝結束。拉得夠大（≥ `maximizeScale`）放開時最大化，縮得夠小（≤ `minimizeScale`）放開時最小化。
///   為什麼要「雙手都抓握」才縮放：說話時兩手舉著比畫是很常見的，不能因此縮放視窗。
/// - 雙手張掌，快速向外一撥＝視窗散開（Mission Control）。
/// - 縮放中一隻手暫時看不清楚：尺寸維持不動，超過 `handGrace` 才結束；回來時以目前尺寸重新對齊，不會跳。
public struct TwoHandExpandGesture: WandGesturePlugin {
    public struct Configuration: Sendable, Equatable {
        /// 兩手都在抓握姿勢多久，才開始縮放。
        public var grabDwell: TimeInterval = 0.1
        /// 縮放中一隻手不能用，最多維持多久。
        public var handGrace: TimeInterval = 0.6
        /// 起手前，兩手短暫不符合條件（姿勢閃一下、距離略小於門檻、被遮一下）多久之內，仍保留已累積的抓握時間。
        public var startGrace: TimeInterval = 0.2
        /// 結束縮放之後，這段時間內不會再開始。
        public var cooldown: TimeInterval = 0.4
        public var maximizeScale = 1.8
        public var minimizeScale = 0.4
        /// 外撥散開：兩掌距離在 `scatterWindow` 內增加這麼多。
        public var scatterGrowth = 0.25
        public var scatterWindow: TimeInterval = 0.5
        public var scatterCooldown: TimeInterval = 1.5
        public init() {}
    }

    public let id = "twoHandExpand"
    public let priority = 80
    public var configuration: Configuration

    private var expanding = false
    private var startDistance = 0.0
    private var lastScale = 1.0
    private var filter = TwoHandResize.DistanceFilter()
    private var holdSince: TimeInterval?
    private var needsRebase = false
    private var bothGrabSince: TimeInterval?
    private var breakSince: TimeInterval?
    private var lastEnd: TimeInterval = -.infinity
    private var palmDistances: [(time: TimeInterval, distance: Double)] = []
    private var lastScatter: TimeInterval = -.infinity
    private var currentHint: String?
    private var lastEpoch = 0

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    public var hint: String? { currentHint }

    public mutating func reset() {
        expanding = false
        holdSince = nil
        needsRebase = false
        bothGrabSince = nil
        breakSince = nil
        palmDistances.removeAll()
        currentHint = nil
    }

    private mutating func end(now: TimeInterval, released: Bool = false) -> GestureOutput {
        let scale = lastScale
        let commit: WindowAction?
        if released && scale >= configuration.maximizeScale { commit = .maximize }
        else if released && scale <= configuration.minimizeScale { commit = .minimize }
        else { commit = nil }
        expanding = false
        holdSince = nil
        needsRebase = false
        bothGrabSince = nil
        lastEnd = now
        currentHint = nil
        return GestureOutput(commands: [.expandEnded(finalScale: scale, commit: commit)])
    }

    public mutating func update(_ input: GestureInput) -> GestureOutput {
        let now = input.now
        if input.sourceEpoch != lastEpoch {
            lastEpoch = input.sourceEpoch
            bothGrabSince = nil
            palmDistances.removeAll()
            if expanding { needsRebase = true }
        }
        guard input.twoHandEnabled, input.mode == .normal, !input.externalGrab, !input.isSuppressed else {
            let wasExpanding = expanding
            let output = wasExpanding ? end(now: now) : GestureOutput.idle
            reset()
            return output
        }
        return expanding ? updateExpanding(input) : updateIdle(input)
    }

    private func distance(_ a: GestureHand, _ b: GestureHand, aspect: Double) -> Double {
        TwoHandResize.distance(a.palm, b.palm, aspectRatio: aspect)
    }

    private mutating func hold(now: TimeInterval) -> GestureOutput {
        needsRebase = true
        if holdSince == nil { holdSince = now }
        currentHint = "另一隻手暫時看不清楚・尺寸維持"
        return GestureOutput(engaged: true)
    }

    private mutating func updateExpanding(_ input: GestureInput) -> GestureOutput {
        let now = input.now
        if let since = holdSince, now - since > configuration.handGrace { return end(now: now) }
        guard let p = input.primary, let s = input.secondary, p.keyJointsClear, s.keyJointsClear else {
            return hold(now: now)
        }
        // 只有確認放開才提交最大／最小化。遮擋時的 unknown、other 或過近距離都不能改尺寸。
        if p.stablePosture == .openPalm || s.stablePosture == .openPalm {
            return end(now: now, released: true)
        }
        let d = distance(p, s, aspect: input.aspectRatio)
        guard p.isGrabbingNow, s.isGrabbingNow, d.isFinite, d >= TwoHandResize.minimumStartDistance else {
            return hold(now: now)
        }
        holdSince = nil
        if needsRebase {
            needsRebase = false
            startDistance = d / lastScale
            filter.reset(to: d, now: now)
        }
        let smoothed = filter.feed(d, now: now)
        let scale = min(max(smoothed / startDistance, TwoHandResize.minimumScale), TwoHandResize.maximumScale)
        lastScale = scale
        var text = "縮放中 \(Int((scale * 100).rounded()))%・放開任一手結束"
        if scale >= configuration.maximizeScale { text = "放開將最大化" }
        if scale <= configuration.minimizeScale { text = "放開將最小化" }
        currentHint = text
        return GestureOutput(commands: [.expandScale(scale)], engaged: true)
    }

    private mutating func updateIdle(_ input: GestureInput) -> GestureOutput {
        let now = input.now
        guard let p = input.primary, let s = input.secondary, p.keyJointsClear, s.keyJointsClear else {
            palmDistances.removeAll()
            if bothGrabSince != nil {
                if holdSince == nil { holdSince = now }
                if let since = holdSince, now - since <= configuration.handGrace {
                    currentHint = "雙手暫時看不清楚"
                    return .idle
                }
            }
            holdSince = nil
            bothGrabSince = nil
            currentHint = input.isUncertain || input.secondary != nil ? "手暫時看不清楚" : nil
            return .idle
        }
        if let since = holdSince, let began = bothGrabSince {
            // 遮擋期間不累計抓握時間，避免重新出現就誤觸。
            bothGrabSince = now - since <= configuration.handGrace ? began + (now - since) : nil
        }
        holdSince = nil
        let d = distance(p, s, aspect: input.aspectRatio)
        currentHint = "雙手就緒・兩手都握拳或捏合，拉開或合攏"

        // 外撥散開：兩掌張開，快速向外。
        if p.stablePosture == .openPalm, s.stablePosture == .openPalm {
            bothGrabSince = nil
            palmDistances.append((now, d))
            palmDistances.removeAll { now - $0.time > configuration.scatterWindow }
            if let smallest = palmDistances.map(\.distance).min(),
               d - smallest >= configuration.scatterGrowth,
               now - lastScatter >= configuration.scatterCooldown, now >= input.quietUntil {
                lastScatter = now
                palmDistances.removeAll()
                return GestureOutput(commands: [.missionControl])
            }
            return .idle
        }
        palmDistances.removeAll()

        let grabbing = p.isGrabbing && s.isGrabbing
        let farEnough = d.isFinite && d >= TwoHandResize.minimumStartDistance
        if grabbing && !farEnough { currentHint = "兩手太近・拉開一點再握" }
        guard grabbing, farEnough else {
            // 單幀的姿勢閃動或距離波動不要清掉已累積的抓握時間，超過 startGrace 才重來。
            if bothGrabSince != nil {
                if breakSince == nil { breakSince = now }
                if let since = breakSince, now - since > configuration.startGrace { bothGrabSince = nil; breakSince = nil }
            }
            return .idle
        }
        breakSince = nil
        if bothGrabSince == nil { bothGrabSince = now }
        guard let since = bothGrabSince, now - since >= configuration.grabDwell, now - lastEnd >= configuration.cooldown else { return .idle }
        expanding = true
        startDistance = d
        filter.reset(to: d, now: now)
        lastScale = 1
        holdSince = nil
        needsRebase = false
        currentHint = "縮放中 100%・放開任一手結束"
        return GestureOutput(commands: [.expandBegan], engaged: true)
    }
}
