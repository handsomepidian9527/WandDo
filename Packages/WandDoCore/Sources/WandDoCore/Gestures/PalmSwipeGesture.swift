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
/// 單手張掌，快速往左或往右橫拂 → `palmSwipe`。Mac 依設定決定是切換桌面（Spaces），還是把視窗掃向相鄰螢幕。
/// 要「快速」才算：慢慢移動手只是在瞄準。剛放開視窗、剛結束縮放之後的一小段時間不判定，
/// 免得一個甩手動作同時觸發兩件事。雙手模式下兩隻手都在畫面中時，不判定（那是外撥散開的範圍）。
public struct PalmSwipeGesture: WandGesturePlugin {
    public let id = "palmSwipe"
    public let priority = 30
    public var detector = SwipeDetector()
    private var lastEpoch = 0

    public init() { detector.minimumSpeed = 0.7 }

    public mutating func reset() { detector.reset() }

    public mutating func update(_ input: GestureInput) -> GestureOutput {
        if lastEpoch != input.sourceEpoch { reset(); lastEpoch = input.sourceEpoch }
        guard !input.isSuppressed, !input.externalGrab, input.mode == .normal, !input.penMode,
              let hand = input.primary,
              hand.observation.posture != .fist, hand.observation.posture != .pinch,
              hand.stablePosture != .fist, hand.stablePosture != .pinch,
              !(input.twoHandEnabled && input.secondary != nil)
        else {
            detector.reset()
            return .idle
        }
        guard input.now >= input.quietUntil else {
            detector.reset()
            return .idle
        }
        if let direction = detector.feed(point: hand.palm, now: input.now, aspectRatio: input.aspectRatio) {
            return GestureOutput(commands: [.palmSwipe(direction)])
        }
        return .idle
    }
}
