import CoreGraphics
import Foundation

/// 單掌橫拂要做什麼（App 設定，手勢本身只回報方向）。
public enum PalmSwipeAction: String, Codable, CaseIterable, Sendable, Equatable {
    /// 切換左右桌面（Spaces）。
    case switchSpace
    /// 把目前視窗掃向相鄰的螢幕。
    case sweepWindow

    public var title: String {
        switch self {
        case .switchSpace: "切換桌面"
        case .sweepWindow: "把視窗掃向相鄰螢幕"
        }
    }
}

/// ④ 單掌橫拂。
///
/// 單手確認張掌（`.openPalm`）進入準備，快速往左或往右橫拂 → `palmSwipe`。
/// 揮動過程容許動態模糊暫時判成 `.other` 與短暫掉幀（≤ 80ms），但不由非張掌直接起手。
/// 剛放開視窗、剛結束縮放之後的一小段時間不判定，雙手模式下兩隻手都在畫面中時也不判定。
public struct PalmSwipeGesture: WandGesturePlugin {
    public let id = "palmSwipe"
    public let priority = 30
    public var detector = SwipeDetector()
    public var dropoutGrace: TimeInterval = 0.08
    public private(set) var isArmed = false
    public private(set) var isSwiping = false

    private var lastEpoch = 0
    private var missingSince: TimeInterval?
    private var swipeSince: TimeInterval?

    public init() {
        detector.minimumSpeed = 0.7
        detector.useSubWindow = true
    }

    public var hint: String? {
        isArmed ? "張掌就緒・快速左右拂" : nil
    }

    public mutating func reset() {
        detector.reset()
        isArmed = false
        isSwiping = false
        missingSince = nil
        swipeSince = nil
    }

    public mutating func update(_ input: GestureInput) -> GestureOutput {
        if lastEpoch != input.sourceEpoch { reset(); lastEpoch = input.sourceEpoch }
        guard input.palmSwipeEnabled, !input.isSuppressed, !input.externalGrab, input.mode == .normal, !input.penMode,
              !(input.twoHandEnabled && input.secondary != nil),
              input.now >= input.quietUntil
        else {
            reset()
            return .idle
        }
        guard let hand = input.primary, !input.isUncertain else {
            // 揮動中短暫掉幀（動態模糊）不立刻清空準備狀態，超過容錯才重置。
            if isArmed {
                if missingSince == nil { missingSince = input.now }
                if let since = missingSince, input.now - since <= dropoutGrace {
                    updateSwiping(now: input.now)
                    return .idle
                }
            }
            reset()
            return .idle
        }
        missingSince = nil

        let posture = hand.observation.posture
        let stable = hand.stablePosture
        if posture == .fist || posture == .pinch || stable == .fist || stable == .pinch {
            reset()
            return .idle
        }

        if !isArmed {
            guard stable == .openPalm else {
                detector.reset()
                isSwiping = false
                swipeSince = nil
                return .idle
            }
            isArmed = true
        } else if posture != .openPalm && posture != .other && stable != .openPalm && stable != .other {
            reset()
            return .idle
        }

        if let direction = detector.feed(point: hand.palm, now: input.now, aspectRatio: input.aspectRatio) {
            reset()
            return GestureOutput(commands: [.palmSwipe(direction)])
        }
        updateSwiping(now: input.now)
        return .idle
    }

    private mutating func updateSwiping(now: TimeInterval) {
        if isArmed && detector.hasActiveMotion(now: now) {
            if swipeSince == nil { swipeSince = now }
            isSwiping = now - (swipeSince ?? now) <= 0.20
        } else {
            swipeSince = nil
            isSwiping = false
        }
    }
}
