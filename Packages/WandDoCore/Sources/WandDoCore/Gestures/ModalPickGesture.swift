import CoreGraphics
import Foundation

/// 總覽（Mission Control）與浮動面板開啟時的確認與取消。
///
/// 手自然舉起指向項目（由 `AimGesture` 負責）；握拳或捏合＝確認；快速橫拂或逾時＝取消。
/// 為了不讓「叫出它的那個動作」被當成確認：要先看到手回到可瞄準姿勢，並且等過 `modalArmDelay`，
/// 之後的握拳或捏合才算。
public struct ModalPickGesture: WandGesturePlugin {
    public let id = "modalPick"
    public let priority = 90
    public var detector = SwipeDetector()
    private var lastEpoch = 0

    private var armed = false
    private var previousGrabbing = false
    private var wasModal = false

    public init() {}

    public mutating func reset() {
        detector.reset()
        armed = false
        previousGrabbing = false
        wasModal = false
    }

    public mutating func update(_ input: GestureInput) -> GestureOutput {
        if lastEpoch != input.sourceEpoch { reset(); lastEpoch = input.sourceEpoch }
        guard input.mode != .normal else {
            if wasModal { reset() }
            return .idle
        }
        if !wasModal {
            wasModal = true
            armed = false
            previousGrabbing = true      // 進入時手可能正握著，要先放開才算
            detector.reset()
        }
        if input.now - input.modalSince > input.modalTimeout {
            reset()
            return GestureOutput(commands: [.cancel])
        }
        guard let hand = input.primary else { return .idle }
        let grabbing = hand.isGrabbing
        defer { previousGrabbing = grabbing }

        if !grabbing, hand.stablePosture != nil { armed = true }
        guard armed, input.now - input.modalSince >= input.modalArmDelay else { return .idle }

        if grabbing, !previousGrabbing {
            reset()
            return GestureOutput(commands: [.confirm])
        }
        if hand.stablePosture == .openPalm,
           detector.feed(point: hand.palm, now: input.now, aspectRatio: input.aspectRatio) != nil {
            reset()
            return GestureOutput(commands: [.cancel])
        }
        return .idle
    }
}
