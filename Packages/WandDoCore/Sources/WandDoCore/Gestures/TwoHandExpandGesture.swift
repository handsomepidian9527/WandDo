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
    private var holdSince: TimeInterval?
    private var needsRebase = false
    private var bothGrabSince: TimeInterval?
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
        palmDistances.removeAll()
        currentHint = nil
    }

    private mutating func end(now: TimeInterval) -> GestureOutput {
        let scale = lastScale
        let commit: WindowAction? = scale >= configuration.maximizeScale ? .maximize : (scale <= configuration.minimizeScale ? .minimize : nil)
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

    private mutating func holdOrEnd(now: TimeInterval) -> GestureOutput {
        needsRebase = true
        if holdSince == nil { holdSince = now }
        if let since = holdSince, now - since > configuration.handGrace { return end(now: now) }
        currentHint = "另一隻手暫時看不清楚・尺寸維持"
        return GestureOutput(engaged: true)
    }

    private mutating func updateExpanding(_ input: GestureInput) -> GestureOutput {
        let now = input.now
        guard let p = input.primary, let s = input.secondary, p.keyJointsClear, s.keyJointsClear else {
            return holdOrEnd(now: now)
        }
        holdSince = nil
        guard p.isGrabbing, s.isGrabbing else { return end(now: now) }
        let d = distance(p, s, aspect: input.aspectRatio)
        if needsRebase {
            // 手剛回來：以「目前距離 ↔ 目前倍率」重新對齊，尺寸不會跳。
            needsRebase = false
            if d >= TwoHandResize.minimumStartDistance { startDistance = d / max(lastScale, 1e-3) }
        }
        let scale = min(max(d / startDistance, TwoHandResize.minimumScale), TwoHandResize.maximumScale)
        lastScale = scale
        var text = "縮放中 \(Int((scale * 100).rounded()))%・放開任一手結束"
        if scale >= configuration.maximizeScale { text = "放開將最大化" }
        if scale <= configuration.minimizeScale { text = "放開將最小化" }
        currentHint = text
        return GestureOutput(commands: [.expandScale(scale)], engaged: true)
    }

    private mutating func updateIdle(_ input: GestureInput) -> GestureOutput {
        let now = input.now
        guard let p = input.primary, let s = input.secondary else {
            bothGrabSince = nil
            palmDistances.removeAll()
            currentHint = input.isUncertain && input.twoHandEnabled ? "手暫時看不清楚" : nil
            return .idle
        }
        guard s.keyJointsClear, p.keyJointsClear else {
            bothGrabSince = nil
            currentHint = "另一隻手暫時看不清楚"
            return .idle
        }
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

        guard p.isGrabbing, s.isGrabbing else {
            bothGrabSince = nil
            return .idle
        }
        if bothGrabSince == nil { bothGrabSince = now }
        guard let since = bothGrabSince, now - since >= configuration.grabDwell, now - lastEnd >= configuration.cooldown else { return .idle }
        guard d >= TwoHandResize.minimumStartDistance else {
            currentHint = "兩手太近・拉開一點再握"
            return .idle
        }
        expanding = true
        startDistance = d
        lastScale = 1
        holdSince = nil
        needsRebase = false
        currentHint = "縮放中 100%・放開任一手結束"
        return GestureOutput(commands: [.expandBegan], engaged: true)
    }
}
