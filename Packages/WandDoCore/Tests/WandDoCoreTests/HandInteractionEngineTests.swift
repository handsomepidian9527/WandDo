import CoreGraphics
import Foundation
import Testing
@testable import WandDoCore

@Suite("HandInteractionEngine：瞄準與鎖定")
struct HandAimAndLockTests {
    private let aimAt = CGPoint(x: 0.5, y: 0.4)

    /// 劍指瞄準 → 捏合鎖定。回傳已經鎖定的 runner。
    private func lockedRunner(configuration: HandInteractionConfiguration = HandInteractionConfiguration()) -> EngineRunner {
        var r = EngineRunner(configuration: configuration)
        r.run(0.5, hand(.point, at: aimAt))
        r.run(0.4, hand(.pinch, at: aimAt, pinchAt: aimAt))
        return r
    }

    @Test func swordPostureMovesTheOrb() {
        var r = EngineRunner()
        r.run(0.5, hand(.point, at: CGPoint(x: 0.3, y: 0.3)))
        #expect(r.count(where: \.isAim) > 5)
        #expect(r.has(.aim(CGPoint(x: 0.3, y: 0.3))))
    }

    @Test func otherPosturesNeverWakeTheOrbInSwordMode() {
        // 打字、托下巴、喝水：手在畫面裡，但不是劍指
        var r = EngineRunner()
        for posture in [HandPosture.other, .fist, .openPalm, .threeFingers, .unknown] {
            r.run(0.5, hand(posture, at: CGPoint(x: 0.5, y: 0.4)))
        }
        #expect(r.count(where: \.isAim) == 0)
        #expect(r.count(where: \.isLock) == 0)
    }

    @Test func freeStyleFollowsAnyRelaxedHandAndUsesThePenGripPoint() {
        var config = HandInteractionConfiguration()
        config.aimStyle = .free
        var r = EngineRunner(configuration: config)
        r.run(0.5, hand(.other, at: CGPoint(x: 0.2, y: 0.2), pinchAt: CGPoint(x: 0.25, y: 0.25)))
        #expect(r.has(.aim(CGPoint(x: 0.25, y: 0.25))))
        #expect(!r.has(.aim(CGPoint(x: 0.2, y: 0.2))))
    }

    @Test func aimLostIsReportedOnceAfterTheHandLeaves() {
        var r = EngineRunner()
        r.run(0.5, hand(.point))
        r.run(1.0, HandSelection.none)
        #expect(r.count(where: { $0 == .aimLost }) == 1)
    }

    @Test func pinchAfterAimingLocksAtThePositionBeforeThePinchMotion() {
        var r = EngineRunner()
        // 先在 (0.4,0.4) 瞄準，然後邊移動邊捏（捏合動作本身會讓指尖晃動）
        r.run(0.5, hand(.point, at: CGPoint(x: 0.4, y: 0.4)))
        r.run(0.1, hand(.point, at: CGPoint(x: 0.45, y: 0.42)))
        r.run(0.5, hand(.pinch, at: CGPoint(x: 0.6, y: 0.6), pinchAt: CGPoint(x: 0.6, y: 0.6)))
        let lock = r.events.compactMap { e -> CGPoint? in if case .lock(let p) = e { p } else { nil } }
        #expect(lock.count == 1)
        // 鎖定位置是捏合之前的瞄準位置，不是晃動後的 (0.6,0.6)
        #expect(lock[0].x < 0.5 && lock[0].y < 0.5)
        #expect(r.engine.isLocked)
    }

    @Test func pinchWithoutAimingFirstDoesNotLock() {
        var r = EngineRunner()
        r.run(1.0, hand(.pinch))
        #expect(r.count(where: \.isLock) == 0)
        #expect(!r.engine.isLocked)
    }

    @Test func pinchLongAfterAimingDoesNotLock() {
        var r = EngineRunner()
        r.run(0.5, hand(.point))
        r.run(2.0, hand(.other))             // 瞄準後放下手 2 秒
        r.run(0.5, hand(.pinch))
        #expect(r.count(where: \.isLock) == 0)
    }

    @Test func firstDragFrameReanchorsSoTheWindowDoesNotJump() {
        var r = lockedRunner()
        r.run(0.3, hand(.pinch, at: aimAt, pinchAt: CGPoint(x: 0.52, y: 0.43)))
        let kinds = r.events.filter { $0.isReanchor || $0.isDrag }
        #expect(kinds.first?.isReanchor == true)
        #expect(r.count(where: \.isReanchor) == 1)
    }

    @Test func lockedHandDragsWithThePinchPointThenTheFingertip() {
        var r = lockedRunner()
        r.run(0.3, hand(.pinch, at: aimAt, pinchAt: CGPoint(x: 0.6, y: 0.5)))
        #expect(r.has(.drag(CGPoint(x: 0.6, y: 0.5))))
        r.clearLog()
        r.run(0.3, hand(.other, at: CGPoint(x: 0.7, y: 0.5), pinchAt: CGPoint(x: 0.65, y: 0.55)))
        // 姿勢改變後追蹤點改變：先重新對齊，再用食指尖
        #expect(r.count(where: \.isReanchor) == 1)
        #expect(r.has(.drag(CGPoint(x: 0.7, y: 0.5))))
    }
}

@Suite("HandInteractionEngine：持筆模式")
struct HandPenModeTests {
    private var free: HandInteractionConfiguration {
        var c = HandInteractionConfiguration()
        c.aimStyle = .free
        return c
    }

    @Test func gripPinchNeverLocksInPenMode() {
        // 握著筆：拇指與食指捏著筆身，看起來就是捏合
        var r = EngineRunner(configuration: free)
        r.run(0.5, hand(.other, at: CGPoint(x: 0.4, y: 0.4)))
        r.run(1.0, hand(.pinch, at: CGPoint(x: 0.5, y: 0.4), pinchAt: CGPoint(x: 0.5, y: 0.4)))
        #expect(r.count(where: \.isLock) == 0)
        #expect(!r.engine.isLocked)
        #expect(r.count(where: \.isAim) > 5)                      // 光球仍然跟著握筆的手
    }

    @Test func squeezeLockedWindowIsNotUnlockedByTheGripPinch() {
        var r = EngineRunner(configuration: free)
        r.run(0.5, hand(.other))
        r.engine.noteExternalLock(true, now: r.time)               // Apple Pencil Squeeze 鎖定
        r.run(0.5, hand(.other))
        r.run(1.0, hand(.pinch))                                   // 握筆的手捏著筆身
        r.run(0.3, hand(.other))
        r.run(1.0, hand(.pinch))
        #expect(r.engine.isLocked)
        #expect(r.count(where: \.isUnlock) == 0)
    }

    @Test func openPalmStillUnlocksInPenMode() {
        var r = EngineRunner(configuration: free)
        r.run(0.5, hand(.other))
        r.engine.noteExternalLock(true, now: r.time)
        r.run(0.5, hand(.other))
        r.run(0.4, hand(.openPalm))
        #expect(r.has(.unlock(.openPalm)))
    }

    @Test func occlusionGraceStillAppliesInPenMode() {
        var r = EngineRunner(configuration: free)
        r.run(0.5, hand(.other))
        r.engine.noteExternalLock(true, now: r.time)
        r.run(1.3, HandSelection.none)
        #expect(r.engine.isLocked)
        r.run(0.5, HandSelection.none)
        #expect(r.has(.unlock(.handLost)))
    }

    @Test func twoHandResizeStillWorksInPenMode() {
        var c = free
        c.twoHandEnabled = true
        var r = EngineRunner(configuration: c)
        let pen = hand(.pinch, at: CGPoint(x: 0.6, y: 0.45), pinchAt: CGPoint(x: 0.6, y: 0.45), chirality: .right)
        r.run(0.5, pen)
        r.engine.noteExternalLock(true, now: r.time)
        r.run(0.5, pen)
        r.run(0.5, pen, secondary: hand(.pinch, at: CGPoint(x: 0.4, y: 0.45), pinchAt: CGPoint(x: 0.4, y: 0.45), chirality: .left))
        #expect(r.has(.resizeBegan))
        #expect(r.engine.isLocked)
    }
}

@Suite("HandInteractionEngine：遮蔽寬限與解鎖")
struct HandOcclusionAndUnlockTests {
    private func lockedRunner(configuration: HandInteractionConfiguration = HandInteractionConfiguration()) -> EngineRunner {
        var r = EngineRunner(configuration: configuration)
        r.run(0.5, hand(.point))
        r.run(0.4, hand(.pinch))
        r.run(0.3, hand(.other))      // 放鬆，繼續持有
        r.clearLog()
        return r
    }

    @Test func occlusionWithinGraceNeverUnlocks() {
        var r = lockedRunner()
        #expect(r.engine.isLocked)
        r.run(1.4, HandSelection.none)                   // 手被擋住／移出鏡頭 1.4 秒
        #expect(r.engine.isLocked)
        #expect(r.count(where: \.isUnlock) == 0)
    }

    @Test func handLostBeyondGraceUnlocks() {
        var r = lockedRunner()
        r.run(1.7, HandSelection.none)
        #expect(!r.engine.isLocked)
        #expect(r.has(.unlock(.handLost)))
        #expect(r.count(where: \.isUnlock) == 1)
        // 解鎖發生在約 1.5 秒之後，不是更早
        let when = r.log.first { $0.event == .unlock(.handLost) }!.time
        #expect(when - 0.0 >= 1.5)
    }

    @Test func handReturningWithinGraceKeepsTheLockAndReanchors() {
        var r = lockedRunner()
        r.run(1.0, HandSelection.none)
        r.run(0.5, hand(.other, at: CGPoint(x: 0.2, y: 0.7)))      // 回來時在完全不同的位置
        #expect(r.engine.isLocked)
        #expect(r.count(where: \.isUnlock) == 0)
        #expect(r.count(where: \.isReanchor) >= 1)                // 視窗不跳：重新對齊
    }

    @Test func aPinchStillHeldAfterReappearingDoesNotUnlock() {
        var r = EngineRunner()
        r.run(0.5, hand(.point))
        r.run(0.4, hand(.pinch))                                  // 捏合鎖定
        r.run(0.6, hand(.pinch))                                  // 鎖定後繼續捏著不放
        #expect(r.engine.isLocked)
        r.clearLog()
        r.run(0.7, HandSelection.none)                            // 遮蔽超過 0.4 秒，穩定姿勢被清掉
        r.run(1.0, hand(.pinch))                                  // 回來時仍捏著，不是「再次捏合」
        #expect(r.count(where: \.isUnlock) == 0)
        #expect(r.engine.isLocked)
    }

    @Test func openPalmUnlocksExplicitly() {
        var r = lockedRunner()
        r.run(0.4, hand(.openPalm))
        #expect(r.has(.unlock(.openPalm)))
        #expect(!r.engine.isLocked)
    }

    @Test func pinchingAgainUnlocks() {
        var r = lockedRunner()                                    // 目前姿勢是放鬆的 other
        r.run(0.5, hand(.pinch))
        #expect(r.has(.unlock(.pinch)))
        #expect(!r.engine.isLocked)
    }

    @Test func aBriefPostureGlitchDoesNotUnlock() {
        var r = lockedRunner()
        r.run(1.0 / 30, hand(.openPalm))                          // 單幀誤判成張開
        r.run(0.5, hand(.other))
        #expect(r.engine.isLocked)
        #expect(r.count(where: \.isUnlock) == 0)
    }

    @Test func squeezeLockWithoutAnyHandNeverAutoUnlocks() {
        // 用 iPad 觸控瞄準、Apple Pencil Squeeze 鎖定：沒有手在鏡頭前，不能因為「手消失」而解鎖
        var r = EngineRunner()
        r.run(0.5, HandSelection.none)
        r.engine.noteExternalLock(true, now: r.time)
        r.run(5.0, HandSelection.none)
        #expect(r.engine.isLocked)
        #expect(r.count(where: \.isUnlock) == 0)
    }

    @Test func squeezeLockWhileTheHandIsVisibleGetsTheOcclusionGrace() {
        var r = EngineRunner()
        r.run(0.5, hand(.point))
        r.engine.noteExternalLock(true, now: r.time)
        r.run(1.2, HandSelection.none)
        #expect(r.engine.isLocked)                                // 寬限期內不解鎖
        r.run(0.6, HandSelection.none)
        #expect(!r.engine.isLocked)                               // 超過 1.5 秒
        #expect(r.has(.unlock(.handLost)))
    }

    @Test func externalUnlockResetsTheState() {
        var r = lockedRunner()
        r.engine.noteExternalLock(false, now: r.time)             // 快揮完成或鎖定失敗
        #expect(!r.engine.isLocked)
        r.run(2.0, HandSelection.none)
        #expect(r.count(where: \.isUnlock) == 0)                  // 不會再重複發出解鎖
    }

    @Test func lockingRightAfterUnlockingIsRefusedDuringTheCooldown() {
        var r = lockedRunner()
        r.run(0.15, hand(.openPalm))                              // 約 0.1 秒時解鎖
        #expect(!r.engine.isLocked)
        r.run(0.15, hand(.point))
        r.run(0.2, hand(.pinch))                                  // 解鎖後不到 0.5 秒就想再鎖 → 冷卻期內拒絕
        #expect(!r.engine.isLocked)
        // 冷卻期過後正常鎖定
        r.run(0.3, hand(.other))
        r.run(0.5, hand(.point))
        r.run(0.4, hand(.pinch))
        #expect(r.engine.isLocked)
    }
}

@Suite("HandInteractionEngine：散開與切桌面")
struct HandScatterAndSwipeTests {
    @Test func fistThenOpenPalmScatters() {
        var r = EngineRunner()
        r.run(0.4, hand(.fist))
        r.run(0.1, hand(.other))
        r.run(0.3, hand(.openPalm))
        #expect(r.has(.scatter))
        #expect(r.count(where: { $0 == .scatter }) == 1)
    }

    @Test func aTouchOfFistIsNotEnough() {
        var r = EngineRunner()
        r.run(0.12, hand(.fist))           // 太短
        r.run(0.5, hand(.openPalm))
        #expect(!r.has(.scatter))
    }

    @Test func openingTooLateIsNotAScatter() {
        var r = EngineRunner()
        r.run(0.5, hand(.fist))
        r.run(1.0, hand(.other))
        r.run(0.5, hand(.openPalm))
        #expect(!r.has(.scatter))
    }

    @Test func scatterHasACooldown() {
        var r = EngineRunner()
        for _ in 0..<2 {
            r.run(0.4, hand(.fist)); r.run(0.1, hand(.other)); r.run(0.3, hand(.openPalm))
        }
        #expect(r.count(where: { $0 == .scatter }) == 1)
    }

    @Test func fistThenOpenWhileLockedOnlyUnlocks() {
        var r = EngineRunner()
        r.run(0.5, hand(.point)); r.run(0.4, hand(.pinch)); r.run(0.3, hand(.other))
        r.clearLog()
        r.run(0.4, hand(.fist)); r.run(0.1, hand(.other)); r.run(0.3, hand(.openPalm))
        #expect(!r.has(.scatter))
        #expect(r.has(.unlock(.openPalm)))
    }

    private func swipe(from x0: Double, to x1: Double, y: Double = 0.4, duration: TimeInterval = 0.3, posture: HandPosture = .threeFingers) -> EngineRunner {
        var r = EngineRunner()
        r.run(0.3, hand(posture, palm: CGPoint(x: x0, y: y)))            // 先讓姿勢穩定
        let steps = Int(duration * 30)
        for i in 1...steps {
            let x = x0 + (x1 - x0) * Double(i) / Double(steps)
            r.run(1.0 / 30, hand(posture, palm: CGPoint(x: x, y: y)))
        }
        return r
    }

    @Test func threeFingerSwipeRightAndLeft() {
        #expect(swipe(from: 0.3, to: 0.7).has(.switchSpace(.right)))
        #expect(swipe(from: 0.7, to: 0.3).has(.switchSpace(.left)))
    }

    @Test func swipeNeedsEnoughDistanceAndHorizontalMotion() {
        #expect(!swipe(from: 0.5, to: 0.55).events.contains { $0.isSwitchSpace })        // 太短
        #expect(!swipe(from: 0.4, to: 0.45, y: 0.4).events.contains { $0.isSwitchSpace })
        var vertical = EngineRunner()
        vertical.run(0.3, hand(.threeFingers, palm: CGPoint(x: 0.5, y: 0.2)))
        for i in 1...9 { vertical.run(1.0 / 30, hand(.threeFingers, palm: CGPoint(x: 0.5 + 0.01 * Double(i), y: 0.2 + 0.04 * Double(i)))) }
        #expect(!vertical.events.contains { $0.isSwitchSpace })                          // 主要是垂直移動
    }

    @Test func twoFingerAimingNeverSwitchesSpaces() {
        // 劍指（兩指）橫向移動是瞄準，不是切桌面
        let r = swipe(from: 0.2, to: 0.8, posture: .point)
        #expect(!r.events.contains { $0.isSwitchSpace })
        #expect(r.count(where: \.isAim) > 5)
    }

    @Test func swipeHasACooldownAndDoesNotFireWhileLocked() {
        var r = swipe(from: 0.2, to: 0.8)
        for i in 1...9 { r.run(1.0 / 30, hand(.threeFingers, palm: CGPoint(x: 0.8 - 0.07 * Double(i), y: 0.4))) }
        #expect(r.count(where: \.isSwitchSpace) == 1)

        var locked = EngineRunner()
        locked.run(0.5, hand(.point)); locked.run(0.4, hand(.pinch)); locked.run(0.3, hand(.other))
        locked.clearLog()
        locked.run(0.3, hand(.threeFingers, palm: CGPoint(x: 0.2, y: 0.4)))
        for i in 1...9 { locked.run(1.0 / 30, hand(.threeFingers, palm: CGPoint(x: 0.2 + 0.07 * Double(i), y: 0.4))) }
        #expect(!locked.events.contains { $0.isSwitchSpace })
    }
}

@Suite("HandInteractionEngine：雙手模式")
struct HandTwoHandTests {
    private var twoHand: HandInteractionConfiguration {
        var c = HandInteractionConfiguration()
        c.twoHandEnabled = true
        return c
    }

    private func right(_ posture: HandPosture, at p: CGPoint = CGPoint(x: 0.6, y: 0.45)) -> HandObservation {
        hand(posture, at: p, pinchAt: p, chirality: .right)
    }
    private func left(_ posture: HandPosture, at p: CGPoint = CGPoint(x: 0.4, y: 0.45)) -> HandObservation {
        hand(posture, at: p, pinchAt: p, chirality: .left)
    }

    private func lockedRunner() -> EngineRunner {
        var r = EngineRunner(configuration: twoHand)
        r.run(0.5, right(.point))
        r.run(0.4, right(.pinch))
        r.run(0.5, right(.other))
        r.clearLog()
        return r
    }

    @Test func bothHandsPinchingWhileLockedResizesAndKeepsTheLock() {
        var r = lockedRunner()
        r.run(0.4, right(.pinch, at: CGPoint(x: 0.6, y: 0.45)), secondary: left(.pinch, at: CGPoint(x: 0.4, y: 0.45)))
        #expect(r.has(.resizeBegan))
        // 兩手拉開一倍（0.2 → 0.4）
        r.run(0.3, right(.pinch, at: CGPoint(x: 0.7, y: 0.45)), secondary: left(.pinch, at: CGPoint(x: 0.3, y: 0.45)))
        let scales = r.events.compactMap { e -> Double? in if case .resize(let s) = e { s } else { nil } }
        #expect(!scales.isEmpty)
        #expect(abs(scales.last! - 2.0) < 0.01)
        #expect(r.engine.isLocked)
        #expect(r.count(where: \.isUnlock) == 0)
        let afterBegan = r.events.drop(while: { $0 != .resizeBegan })
        #expect(!afterBegan.contains { $0.isDrag })               // 縮放開始之後不再拖曳
    }

    @Test func bringingHandsTogetherShrinks() {
        var r = lockedRunner()
        r.run(0.4, right(.pinch, at: CGPoint(x: 0.7, y: 0.45)), secondary: left(.pinch, at: CGPoint(x: 0.3, y: 0.45)))   // 0.4
        r.run(0.3, right(.pinch, at: CGPoint(x: 0.6, y: 0.45)), secondary: left(.pinch, at: CGPoint(x: 0.4, y: 0.45)))   // 0.2
        let scales = r.events.compactMap { e -> Double? in if case .resize(let s) = e { s } else { nil } }
        #expect(abs(scales.last! - 0.5) < 0.01)
    }

    @Test func releasingOneHandEndsResizeButStaysLocked() {
        var r = lockedRunner()
        r.run(0.4, right(.pinch), secondary: left(.pinch))
        r.run(0.4, right(.pinch), secondary: left(.other))
        #expect(r.has(.resizeEnded))
        #expect(r.engine.isLocked)
        #expect(!r.has(.unlock(.pinch)))
        // 縮放剛結束，這隻手還捏著，不會被當成解鎖
        r.run(0.5, right(.pinch), secondary: left(.other))
        #expect(r.engine.isLocked)
    }

    @Test func aSinglePinchUnlocksWhenNoSecondHandIsInView() {
        var r = lockedRunner()
        r.run(0.5, right(.pinch))                                 // 畫面中沒有另一隻手：再捏一次＝放開（和單手一樣）
        #expect(r.has(.unlock(.pinch)))
        #expect(!r.has(.resizeBegan))
    }

    @Test func withTheSecondHandInViewAPinchWaitsForResizeInsteadOfUnlocking() {
        var r = lockedRunner()
        r.run(1.0, right(.pinch), secondary: left(.other))        // 主手先捏、另一隻手在畫面中：不會放開，也沒有時間限制
        #expect(r.count(where: \.isUnlock) == 0)
        #expect(r.engine.isLocked)
        #expect(r.engine.twoHandStatus == .ready)
        r.run(0.4, right(.pinch), secondary: left(.pinch))        // 想到才捏另一隻：開始縮放
        #expect(r.has(.resizeBegan))
        #expect(r.engine.isLocked)
    }

    @Test func singleHandModeNeverResizes() {
        var r = EngineRunner()                                    // twoHandEnabled = false
        r.run(0.5, right(.point)); r.run(0.4, right(.pinch)); r.run(0.5, right(.other))
        r.clearLog()
        r.run(0.5, right(.pinch), secondary: left(.pinch))        // 單手模式：第二隻手被忽略
        #expect(!r.has(.resizeBegan))
        #expect(r.has(.unlock(.pinch)))
    }

    @Test func handsTooCloseToStartDoNotResize() {
        var r = lockedRunner()
        r.run(0.5, right(.pinch, at: CGPoint(x: 0.51, y: 0.45)), secondary: left(.pinch, at: CGPoint(x: 0.5, y: 0.45)))
        #expect(!r.has(.resizeBegan))
    }

    @Test func bothOpenPalmsPushingApartScatters() {
        var r = EngineRunner(configuration: twoHand)
        r.run(0.3, right(.openPalm, at: CGPoint(x: 0.55, y: 0.4)), secondary: left(.openPalm, at: CGPoint(x: 0.45, y: 0.4)))
        for i in 1...12 {
            let d = 0.05 + 0.03 * Double(i)                       // 在 0.4 秒內從 0.1 拉開到 0.46
            r.run(1.0 / 30, right(.openPalm, at: CGPoint(x: 0.5 + d, y: 0.4)), secondary: left(.openPalm, at: CGPoint(x: 0.5 - d, y: 0.4)))
        }
        #expect(r.has(.scatter))
    }

    @Test func twoOpenPalmsStayingStillDoNotScatter() {
        var r = EngineRunner(configuration: twoHand)
        r.run(2.0, right(.openPalm, at: CGPoint(x: 0.7, y: 0.4)), secondary: left(.openPalm, at: CGPoint(x: 0.3, y: 0.4)))
        #expect(!r.has(.scatter))
    }

    @Test func theIdleSecondHandIsIgnoredWhileAiming() {
        var r = EngineRunner(configuration: twoHand)
        r.run(0.5, right(.point, at: CGPoint(x: 0.6, y: 0.4)), secondary: left(.other, at: CGPoint(x: 0.2, y: 0.4)))
        let aims = r.events.compactMap { e -> CGPoint? in if case .aim(let p) = e { p } else { nil } }
        #expect(!aims.isEmpty)
        #expect(aims.allSatisfy { $0 == CGPoint(x: 0.6, y: 0.4) })
    }
}

@Suite("DualCameraFusion")
struct DualCameraFusionTests {
    private func reading(_ confidence: Float, at p: CGPoint = CGPoint(x: 0.5, y: 0.5), time: TimeInterval) -> DualCameraFusion.Reading {
        DualCameraFusion.Reading(selection: HandSelection(primary: hand(.point, at: p, confidence: confidence)), time: time)
    }

    @Test func singleSourceDrivesTheOrb() {
        var f = DualCameraFusion()
        let out = f.update(mac: reading(0.8, time: 0), pad: nil, now: 0)
        #expect(out.source == .mac)
        #expect(out.selection.primary != nil)
        var g = DualCameraFusion()
        #expect(g.update(mac: nil, pad: reading(0.6, time: 0), now: 0).source == .pad)
    }

    @Test func noHandAnywhereMeansNoSource() {
        var f = DualCameraFusion()
        _ = f.update(mac: reading(0.8, time: 0), pad: nil, now: 0)
        let out = f.update(mac: nil, pad: nil, now: 1)
        #expect(out.source == nil)
        #expect(out.selection.primary == nil)
    }

    @Test func aSlightlyBetterOtherSourceDoesNotTakeOver() {
        var f = DualCameraFusion()
        var t = 0.0
        _ = f.update(mac: reading(0.80, time: t), pad: nil, now: t)    // Mac 先成為負責的一端
        for _ in 0..<60 {                                          // 2 秒，pad 只高 0.1（< 門檻 0.15）
            t += 1.0 / 30
            _ = f.update(mac: reading(0.80, time: t), pad: reading(0.90, time: t), now: t)
        }
        #expect(f.activeSource == .mac)
    }

    @Test func aClearlyBetterSourceMustLeadForTheDwellTimeFirst() {
        var f = DualCameraFusion()
        var t = 0.0
        _ = f.update(mac: reading(0.5, time: t), pad: nil, now: t)
        // pad 領先 0.35，但只持續 0.2 秒（< dwell 0.3）→ 不切換
        for _ in 0..<6 {
            t += 1.0 / 30
            _ = f.update(mac: reading(0.5, time: t), pad: reading(0.85, time: t), now: t)
        }
        #expect(f.activeSource == .mac)
        // 再持續到超過 dwell 與 minimumHold → 切換
        for _ in 0..<30 {
            t += 1.0 / 30
            _ = f.update(mac: reading(0.5, time: t), pad: reading(0.85, time: t), now: t)
        }
        #expect(f.activeSource == .pad)
    }

    @Test func aFlickeringChallengerNeverSwitches() {
        var f = DualCameraFusion()
        var t = 0.0
        _ = f.update(mac: reading(0.7, time: t), pad: nil, now: t)
        for i in 0..<90 {                                          // pad 的信心度忽高忽低，每 0.2 秒翻一次
            t += 1.0 / 30
            let padScore: Float = (i / 6) % 2 == 0 ? 0.95 : 0.6
            _ = f.update(mac: reading(0.7, time: t), pad: reading(padScore, time: t), now: t)
        }
        #expect(f.activeSource == .mac)
    }

    @Test func minimumHoldPreventsPingPong() {
        var f = DualCameraFusion()
        var t = 0.0
        _ = f.update(mac: reading(0.4, time: t), pad: nil, now: t)
        var switchedAt: TimeInterval?
        for _ in 0..<40 {
            t += 1.0 / 30
            _ = f.update(mac: reading(0.4, time: t), pad: reading(0.9, time: t), now: t)
            if f.activeSource == .pad, switchedAt == nil { switchedAt = t }
        }
        let flipTime = try! #require(switchedAt)
        #expect(f.activeSource == .pad)
        // 在切換的當下立刻反過來：mac 變好，但在 minimumHold（0.6 秒）內不能再切回去
        t = flipTime
        while t - flipTime < 0.5 {
            t += 1.0 / 30
            _ = f.update(mac: reading(0.95, time: t), pad: reading(0.3, time: t), now: t)
        }
        #expect(f.activeSource == .pad)
    }

    @Test func occludedActiveSourceHandsOverImmediately() {
        var f = DualCameraFusion()
        var t = 0.0
        for _ in 0..<10 { t += 1.0 / 30; _ = f.update(mac: reading(0.9, time: t), pad: reading(0.5, time: t), now: t) }
        #expect(f.activeSource == .mac)
        // Mac 鏡頭的資料停了（手被擋住）：超過 stale 時間後，iPad 立刻接管，不需要等 dwell
        let lastMacTime = t
        while t - lastMacTime < 0.3 {
            t += 1.0 / 30
            _ = f.update(mac: reading(0.9, time: lastMacTime), pad: reading(0.5, time: t), now: t)
        }
        #expect(f.activeSource == .pad)
    }

    @Test func takeoverIsBlendedSoTheOrbDoesNotJump() {
        var f = DualCameraFusion()
        var t = 0.0
        let macPoint = CGPoint(x: 0.3, y: 0.3), padPoint = CGPoint(x: 0.6, y: 0.5)
        var last: CGPoint = .zero
        for _ in 0..<10 {
            t += 1.0 / 30
            last = f.update(mac: reading(0.9, at: macPoint, time: t), pad: nil, now: t).selection.primary!.pointTip
        }
        #expect(last == macPoint)
        // Mac 的手消失，iPad 接管（座標差很大）
        let lostAt = t
        var firstTakeover: CGPoint?
        var final: CGPoint = .zero
        for _ in 0..<30 {
            t += 1.0 / 30
            let out = f.update(mac: reading(0.9, at: macPoint, time: lostAt), pad: reading(0.9, at: padPoint, time: t), now: t)
            if out.source == .pad, firstTakeover == nil { firstTakeover = out.selection.primary?.pointTip }
            if let p = out.selection.primary?.pointTip, out.source == .pad { final = p }
        }
        let first = try! #require(firstTakeover)
        #expect(hypot(first.x - macPoint.x, first.y - macPoint.y) < hypot(padPoint.x - macPoint.x, padPoint.y - macPoint.y) * 0.5)   // 一開始還靠近舊位置
        #expect(abs(final.x - padPoint.x) < 1e-9 && abs(final.y - padPoint.y) < 1e-9)                                                // 混合結束後完全是新位置
    }

    @Test func secondaryHandPassesThroughUntouched() {
        var f = DualCameraFusion()
        let second = hand(.pinch, at: CGPoint(x: 0.1, y: 0.1), chirality: .left)
        let r = DualCameraFusion.Reading(selection: HandSelection(primary: hand(.point), secondary: second), time: 0)
        #expect(f.update(mac: r, pad: nil, now: 0).selection.secondary == second)
    }
}
