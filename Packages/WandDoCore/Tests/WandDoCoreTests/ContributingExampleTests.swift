import CoreGraphics
import Foundation
import Testing
@testable import WandDoCore

// CONTRIBUTING.md 裡的範例必須真的能編譯、能通過測試：這裡逐字放一份，文件改了就要一起改。

/// One line: what the user does, and what happens.
public struct ThumbsUpGesture: WandGesturePlugin {
    public let id = "thumbsUp"      // unique; registering the same id replaces the old plugin
    public let priority = 40        // higher runs first; an engaged plugin suppresses lower ones
    private var since: TimeInterval?

    public init() {}

    public mutating func reset() { since = nil }

    public mutating func update(_ input: GestureInput) -> GestureOutput {
        // Always use input.now, never the system clock.
        guard !input.isSuppressed, input.mode == .normal,
              let hand = input.primary, hand.stablePosture == .other     // pick your own condition
        else { since = nil; return .idle }
        since = since ?? input.now
        if input.now - since! >= 0.5 {
            since = nil
            return GestureOutput(commands: [.palmSwipe(.left)])          // emit a standard WandCommand
        }
        return .idle
    }
}

@Suite("CONTRIBUTING.md 範例")
struct ContributingExampleTests {
    @Test func holdingForHalfASecondFires() {
        var r = EngineRunner(plugins: [ThumbsUpGesture()])
        r.run(0.3, palmHand(.other, at: CGPoint(x: 0.5, y: 0.4)))
        #expect(!r.commands.contains { $0.isSwipe })     // too early
        r.run(0.5, palmHand(.other, at: CGPoint(x: 0.5, y: 0.4)))
        #expect(r.commands.contains { $0.isSwipe })
    }

    @Test func aNearMissDoesNotFire() {
        var r = EngineRunner(plugins: [ThumbsUpGesture()])
        r.run(1.0, palmHand(.openPalm, at: CGPoint(x: 0.5, y: 0.4)))     // wrong posture
        r.run(1.0, nil)                                                   // hand missing
        #expect(!r.commands.contains { $0.isSwipe })
    }
}
