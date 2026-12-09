import CoreGraphics
import Foundation

/// ① 自然舉手瞄準。
///
/// 不需要任何特殊手勢：單手自然舉進上方有效區（下方鍵盤區由忽略區擋掉），穩定約 0.04 秒，光球就平順浮現，
/// 並跟著手掌移動。手握成拳或捏合時是「抓取」，光球停在原地，不再更新。
/// 持筆模式（握筆本身像捏合）：握筆處就是瞄準點，只有張掌、握拳、三指併攏不瞄準。
public struct AimGesture: WandGesturePlugin {
    public struct Configuration: Sendable, Equatable {
        /// 手穩定出現多久，光球才浮現。
        public var entryDwell: TimeInterval = 0.04
        /// 手消失多久，才回報 `aimLost`（光球淡出）。
        public var aimLostDelay: TimeInterval = 0.3
        public init() {}
    }

    public let id = "aim"
    public let priority = 10
    public var configuration: Configuration

    private var tracker: AimTracker
    private var active = false
    private var lastSeen: TimeInterval?

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        tracker = AimTracker(entryDwell: configuration.entryDwell)
    }

    public mutating func reset() {
        tracker.reset()
        active = false
        lastSeen = nil
    }

    /// 這個姿勢算不算「在瞄準」。
    static func isAimPosture(_ posture: HandPosture?, penMode: Bool) -> Bool {
        guard let posture, posture != .unknown else { return false }
        return penMode ? ![.fist, .openPalm, .threeFingers].contains(posture) : (posture != .pinch && posture != .fist)
    }

    public mutating func update(_ input: GestureInput) -> GestureOutput {
        if input.isSuppressed || input.externalGrab {
            tracker.lose()
            return .idle
        }
        var commands: [WandCommand] = []
        if let hand = input.primary {
            lastSeen = input.now
            if Self.isAimPosture(hand.stablePosture, penMode: input.penMode) {
                let point = hand.aimPoint(penMode: input.penMode)
                if tracker.feed(point: point, now: input.now) {
                    active = true
                    commands.append(.aim(point))
                }
            } else {
                tracker.lose()
            }
        } else {
            tracker.lose()
            // 信心不足時手其實還在，不要讓光球淡出。
            if active, !input.isUncertain, let seen = lastSeen, input.now - seen > configuration.aimLostDelay {
                active = false
                commands.append(.aimLost)
            }
        }
        return GestureOutput(commands: commands)
    }
}
