import CoreGraphics
import Foundation
import Testing
@testable import WandDoCore

// 針對「正常移動被當成快揮」「指標抖動」「瞄準選錯視窗」的修正。

private func buffer(_ samples: [VelocitySample]) -> VelocityRingBuffer {
    var b = VelocityRingBuffer(capacity: 128)
    samples.forEach { b.append($0) }
    return b
}

/// 在 `point` 靜止，每 1/30 秒一筆。
private func rest(at point: CGPoint, from start: TimeInterval, duration: TimeInterval) -> [VelocitySample] {
    let steps = Int((duration * 30).rounded())
    return (0...steps).map { VelocitySample(time: start + Double($0) / 30, position: point) }
}

/// 直線移動，每 0.01 秒一筆。
private func stroke(from a: CGPoint, to b: CGPoint, start: TimeInterval, duration: TimeInterval) -> [VelocitySample] {
    let steps = Int((duration / 0.01).rounded())
    return (1...steps).map { i in
        let t = Double(i) / Double(steps)
        return VelocitySample(time: start + duration * t, position: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
    }
}

private var strictConfig: FlickConfiguration {
    var c = FlickConfiguration()
    c.minimumStraightness = 0.8
    c.restBeforeDuration = 0.15
    return c
}

@Suite("快揮：不要把正常移動當成快揮")
struct FlickIntentTests {
    @Test func aDeliberateFlickAfterAPauseIsStillRecognised() throws {
        let samples = rest(at: .zero, from: 0, duration: 0.3) + stroke(from: .zero, to: CGPoint(x: 100, y: 0), start: 0.3, duration: 0.1)
        let r = try #require(FlickClassifier.classify(buffer: buffer(samples), configuration: strictConfig))
        #expect(r.action == .snapRight)
    }

    @Test func slowlyDraggingAcrossTheScreenIsNotAFlick() {
        // 以 700 pt/s 持續拖了 0.5 秒：最後 100 ms 的速度超過門檻（600），舊規則會誤判成快揮。
        let drag = stroke(from: .zero, to: CGPoint(x: 350, y: 0), start: 0, duration: 0.5)
        let samples = [VelocitySample(time: 0, position: .zero)] + drag
        #expect(FlickClassifier.classify(buffer: buffer(samples)) != nil)                        // 沒有「先靜止」規則時：誤判
        #expect(FlickClassifier.classify(buffer: buffer(samples), configuration: strictConfig) == nil)   // 有規則：不誤判
    }

    @Test func aFlickWithoutEnoughHistoryIsRefusedRatherThanGuessed() {
        // 剛鎖定、還沒累積足夠的靜止樣本：寧可不動，也不要突然搬視窗。
        let samples = stroke(from: .zero, to: CGPoint(x: 100, y: 0), start: 0, duration: 0.1)
        #expect(FlickClassifier.classify(buffer: buffer(samples), configuration: strictConfig) == nil)
    }

    @Test func aWigglyPathIsNotAFlick() {
        // 淨位移夠大，但路徑來回抖動：直線度很低。
        let xs: [CGFloat] = [0, 50, 5, 55, 10, 60, 100]
        let wiggle = xs.enumerated().map { VelocitySample(time: 0.3 + Double($0.offset) * 0.015, position: CGPoint(x: $0.element, y: 0)) }
        let samples = rest(at: .zero, from: 0, duration: 0.3) + wiggle
        #expect(FlickClassifier.classify(buffer: buffer(samples)) != nil)
        #expect(FlickClassifier.classify(buffer: buffer(samples), configuration: strictConfig) == nil)
    }

    @Test func castStillWorksWhenTheFlickIsFastStraightAndStartsFromRest() throws {
        let samples = rest(at: .zero, from: 0, duration: 0.3) + stroke(from: .zero, to: CGPoint(x: 400, y: 0), start: 0.3, duration: 0.1)
        let r = try #require(FlickClassifier.classify(buffer: buffer(samples), castTargets: [.right: 7], configuration: strictConfig))
        #expect(r.action == .cast(toDisplay: 7))
    }

    @Test func previewScaleShowsWhatAFasterFlickWouldDo() throws {
        // 速度 500 pt/s：還不到門檻（600），但預覽（門檻 ×0.55）可以先顯示「再快一點會貼右半屏」。
        let samples = rest(at: .zero, from: 0, duration: 0.3) + stroke(from: .zero, to: CGPoint(x: 50, y: 0), start: 0.3, duration: 0.1)
        #expect(FlickClassifier.classify(buffer: buffer(samples), configuration: strictConfig) == nil)
        let preview = try #require(FlickClassifier.classify(buffer: buffer(samples), configuration: strictConfig.scaled(speedBy: 0.55)))
        #expect(preview.action == .snapRight)
    }

    @Test func trackerPeekHonoursTheRestRuleToo() {
        var tracker = FlickTracker(configuration: strictConfig)
        tracker.begin()
        // 持續移動
        for i in 0..<20 { tracker.record(VelocitySample(time: Double(i) * 0.03, position: CGPoint(x: Double(i) * 25, y: 0))) }
        #expect(tracker.peek() == nil)
    }
}

@Suite("PointerStabilizer")
struct PointerStabilizerTests {
    @Test func jitterInsideTheDeadZoneDoesNotMoveThePointer() {
        var s = PointerStabilizer(radius: 3)
        let first = s.apply(CGPoint(x: 100, y: 100))
        let outputs = [CGPoint(x: 101, y: 100.5), CGPoint(x: 99, y: 101), CGPoint(x: 100.5, y: 99)].map { s.apply($0) }
        #expect(first == CGPoint(x: 100, y: 100))
        #expect(outputs.allSatisfy { $0 == CGPoint(x: 100, y: 100) })
    }

    @Test func leavingTheDeadZoneIsContinuousNotAJump() {
        var s = PointerStabilizer(radius: 3)
        _ = s.apply(CGPoint(x: 100, y: 100))
        let out = s.apply(CGPoint(x: 104, y: 100))        // 超出 1 點
        #expect(abs(out.x - 101) < 1e-9)                  // 只走超出的那一段，不是跳到 104，也不是 103
    }

    @Test func fastMovementKeepsUpWithAtMostTheRadiusOfLag() {
        var s = PointerStabilizer(radius: 3)
        _ = s.apply(.zero)
        var out = CGPoint.zero
        for x in stride(from: 10.0, through: 500, by: 10) { out = s.apply(CGPoint(x: x, y: 0)) }
        #expect(abs(500 - out.x) <= 3 + 1e-9)             // 落後最多一個半徑，不會越拖越慢
    }

    @Test func resetAndZeroRadius() {
        var s = PointerStabilizer(radius: 5)
        _ = s.apply(CGPoint(x: 10, y: 10))
        s.reset()
        #expect(s.apply(CGPoint(x: 50, y: 50)) == CGPoint(x: 50, y: 50))
        var off = PointerStabilizer(radius: 0)
        _ = off.apply(.zero)
        #expect(off.apply(CGPoint(x: 0.1, y: 0)) == CGPoint(x: 0.1, y: 0))
    }
}

@Suite("TargetStabilizer")
struct TargetStabilizerTests {
    // 由前到後：B 在 A 上面，兩者重疊。
    private let b = WindowInfo(id: 2, pid: 2, ownerName: "B", frame: CGRect(x: 400, y: 100, width: 300, height: 300))
    private let a = WindowInfo(id: 1, pid: 1, ownerName: "A", frame: CGRect(x: 0, y: 0, width: 500, height: 400))
    private var windows: [WindowInfo] { [b, a] }

    @Test func picksTheTopmostWindowAtFirst() {
        var s = TargetStabilizer()
        #expect(s.update(pointer: CGPoint(x: 450, y: 150), windows: windows, now: 0) == 2)
        var t = TargetStabilizer()
        #expect(t.update(pointer: CGPoint(x: 100, y: 100), windows: windows, now: 0) == 1)
    }

    @Test func movingIntoAnOverlappingWindowNeedsAShortDwell() {
        var s = TargetStabilizer()
        _ = s.update(pointer: CGPoint(x: 100, y: 100), windows: windows, now: 0)       // A
        #expect(s.update(pointer: CGPoint(x: 450, y: 150), windows: windows, now: 0.02) == 1)   // 剛進入 B 與 A 的重疊處：先維持 A
        #expect(s.update(pointer: CGPoint(x: 450, y: 150), windows: windows, now: 0.20) == 2)   // 停留夠久：換成 B
    }

    @Test func jitterAcrossAWindowEdgeDoesNotFlipTheTarget() {
        var s = TargetStabilizer()
        _ = s.update(pointer: CGPoint(x: 490, y: 50), windows: windows, now: 0)        // 在 A 內
        // 在 A 的右邊緣 (x=500) 來回抖動 ±6 點
        for (i, x) in [496, 504, 497, 506, 495, 503].enumerated() {
            #expect(s.update(pointer: CGPoint(x: Double(x), y: 50), windows: windows, now: Double(i) * 0.02) == 1)
        }
    }

    @Test func leavingTheWindowBeyondTheMarginSwitchesImmediately() {
        var s = TargetStabilizer()
        _ = s.update(pointer: CGPoint(x: 100, y: 100), windows: windows, now: 0)
        #expect(s.update(pointer: CGPoint(x: 800, y: 700), windows: windows, now: 0.01) == nil)   // 離開很遠、也沒有別的視窗
    }

    @Test func snapsToANearbyWindowWhenThePointerIsInAGap() {
        var s = TargetStabilizer()
        #expect(s.update(pointer: CGPoint(x: 510, y: 50), windows: [a], now: 0) == 1)      // 離 A 的右邊 10 點：吸附
        var far = TargetStabilizer()
        #expect(far.update(pointer: CGPoint(x: 560, y: 50), windows: [a], now: 0) == nil) // 60 點：太遠
    }

    @Test func aVanishedTargetIsReplacedAtOnce() {
        var s = TargetStabilizer()
        _ = s.update(pointer: CGPoint(x: 100, y: 100), windows: windows, now: 0)
        #expect(s.update(pointer: CGPoint(x: 100, y: 100), windows: [b], now: 0.01) == nil)
    }
}

@Suite("HandInteractionEngine：辨識不確定時暫停")
struct HandUncertaintyTests {
    private let weak = hand(.point, confidence: 0.1)
    private let good = hand(.point, confidence: 0.9)

    @Test func lowConfidenceNeverAimsAndIsReportedOnce() {
        var r = EngineRunner()
        r.run(1.0, weak)
        #expect(r.count(where: \.isAim) == 0)
        #expect(r.count(where: { $0 == .uncertain(true) }) == 1)
        #expect(r.engine.isUncertain)
        #expect(r.engine.phase == .uncertain)
        r.run(0.5, good)
        #expect(r.count(where: { $0 == .uncertain(false) }) == 1)
        #expect(!r.engine.isUncertain)
    }

    @Test func aLowConfidencePinchNeverLocks() {
        var r = EngineRunner()
        r.run(0.5, good)
        r.run(0.6, hand(.pinch, confidence: 0.1))
        #expect(r.count(where: \.isLock) == 0)
    }

    @Test func lockedWindowIsFrozenWhileUncertainNotDroppedOrDragged() {
        var r = EngineRunner()
        r.run(0.5, good); r.run(0.4, hand(.pinch)); r.run(0.3, hand(.other))
        #expect(r.engine.isLocked)
        r.clearLog()
        r.run(1.0, hand(.openPalm, confidence: 0.1))      // 辨識不穩，剛好像是張掌
        #expect(r.engine.isLocked)
        #expect(r.count(where: \.isUnlock) == 0)
        #expect(r.count(where: \.isDrag) == 0)            // 不拖曳：視窗原地不動
    }

    @Test func thePreviewIsKeptWhileUncertainInsteadOfFadingAway() {
        var r = EngineRunner()
        r.run(0.5, good)
        r.run(1.5, weak)
        #expect(r.count(where: { $0 == .aimLost }) == 0)
    }

    @Test func recoveringAfterBeingUncertainReanchorsTheDrag() {
        var r = EngineRunner()
        r.run(0.5, good); r.run(0.4, hand(.pinch)); r.run(0.3, hand(.other))
        r.run(0.8, weak)
        r.clearLog()
        r.run(0.3, hand(.other, at: CGPoint(x: 0.2, y: 0.7)))   // 恢復時手在別的位置
        #expect(r.count(where: \.isReanchor) >= 1)               // 視窗不會跳過去
    }
}

@Suite("HandInteractionEngine：意圖仲裁（總覽、面板、解鎖）")
struct HandModeArbitrationTests {
    private func lockedRunner() -> EngineRunner {
        var r = EngineRunner()
        r.run(0.5, hand(.point)); r.run(0.4, hand(.pinch)); r.run(0.3, hand(.other))
        r.clearLog()
        return r
    }

    @Test func holdingAnOpenPalmOpensThePalette() {
        var r = EngineRunner()
        r.run(1.0, hand(.openPalm))
        #expect(r.has(.openPalette))
        #expect(r.engine.mode == .palette)
        #expect(r.engine.phase == .palette)
    }

    @Test func wavingAnOpenHandDoesNotOpenThePalette() {
        var r = EngineRunner()
        for i in 0..<30 {
            let x = 0.3 + 0.4 * (i % 2 == 0 ? 0 : 1)                 // 左右揮手
            r.run(1.0 / 30, hand(.openPalm, at: CGPoint(x: x, y: 0.4), palm: CGPoint(x: x, y: 0.5)))
        }
        #expect(!r.has(.openPalette))
    }

    @Test func aBriefOpenPalmDoesNotOpenThePalette() {
        var r = EngineRunner()
        r.run(0.4, hand(.openPalm))
        r.run(0.5, hand(.other))
        #expect(!r.has(.openPalette))
    }

    @Test func openingTheHandToDropAWindowOnlyUnlocksItAndNeverOpensThePalette() {
        var r = lockedRunner()
        r.run(0.4, hand(.openPalm))
        #expect(r.has(.unlock(.openPalm)))
        r.run(3.0, hand(.openPalm))                                   // 手一直張著
        #expect(!r.has(.openPalette))
        // 手放鬆之後再張掌停留，才會叫出面板：這是「兩個分開的意圖」
        r.run(0.5, hand(.other))
        r.run(1.0, hand(.openPalm))
        #expect(r.has(.openPalette))
    }

    @Test func fistThenOpenGoesToTheOverviewAndNotThePalette() {
        var r = EngineRunner()
        r.run(0.4, hand(.fist)); r.run(0.1, hand(.other)); r.run(0.3, hand(.openPalm))
        #expect(r.has(.scatter))
        #expect(r.engine.mode == .overview)
        r.run(2.0, hand(.openPalm))                                   // 張掌繼續停著
        #expect(!r.has(.openPalette))
        #expect(!r.has(.cancel))                                      // 開啟的那個張掌本身不會取消總覽
        #expect(r.engine.mode == .overview)
    }

    @Test func inTheOverviewPointingThenPinchingConfirmsOnce() {
        var r = EngineRunner()
        r.run(0.4, hand(.fist)); r.run(0.1, hand(.other)); r.run(0.3, hand(.openPalm))
        r.clearLog()
        r.run(0.5, hand(.point, at: CGPoint(x: 0.4, y: 0.4)))
        #expect(r.count(where: \.isAim) > 3)                          // 總覽中也能瞄準
        r.run(0.4, hand(.pinch, at: CGPoint(x: 0.4, y: 0.4)))
        #expect(r.count(where: { $0 == .confirm }) == 1)
        #expect(r.engine.mode == .normal)
        #expect(r.count(where: \.isLock) == 0)                        // 這次捏合是「確認」，不是「鎖定」
    }

    @Test func thePinchRightAfterOpeningIsNotAConfirmation() {
        var r = EngineRunner()
        r.run(1.0, hand(.openPalm))                                   // 叫出面板
        r.clearLog()
        r.run(0.1, hand(.pinch))                                      // 還沒離開過張掌／太快：不算
        #expect(!r.has(.confirm))
    }

    @Test func openPalmOrFistCancelsOnlyAfterTheHandHasLeftTheOpeningPose() {
        var r = EngineRunner()
        r.run(1.0, hand(.openPalm))                                   // 開面板
        r.clearLog()
        r.run(1.5, hand(.openPalm))                                   // 仍然張著：不取消
        #expect(!r.has(.cancel))
        r.run(0.4, hand(.point))                                      // 離開開啟姿勢
        r.run(0.4, hand(.fist))
        #expect(r.has(.cancel))
        #expect(r.engine.mode == .normal)
    }

    @Test func modalsTimeOut() {
        var r = EngineRunner()
        r.run(1.0, hand(.openPalm))
        r.clearLog()
        r.run(10.5, hand(.other))
        #expect(r.has(.cancel))
        #expect(r.engine.mode == .normal)
    }

    @Test func theModeCannotBeEnteredWhileAWindowIsLocked() {
        var r = lockedRunner()
        r.engine.enter(.palette, now: r.time)
        #expect(r.engine.mode == .normal)
    }

    @Test func noLockingOrSwipingWhileThePaletteIsOpen() {
        var r = EngineRunner()
        r.run(1.0, hand(.openPalm))
        r.run(0.3, hand(.point))
        r.clearLog()
        r.run(0.5, hand(.threeFingers, palm: CGPoint(x: 0.3, y: 0.4)))
        for i in 1...9 { r.run(1.0 / 30, hand(.threeFingers, palm: CGPoint(x: 0.3 + 0.07 * Double(i), y: 0.4))) }
        #expect(!r.events.contains { $0.isSwitchSpace })
    }

    @Test func pinchPendingIsVisibleBeforeTheLockIsCommitted() {
        var r = EngineRunner()
        r.run(0.5, hand(.point))
        r.run(1.0 / 30, hand(.pinch))                                 // 剛開始捏：還沒穩定
        #expect(r.engine.isPinchPending)
        #expect(!r.engine.isLocked)
        r.run(0.3, hand(.pinch))
        #expect(r.engine.isLocked)
        #expect(!r.engine.isPinchPending)
    }

    @Test func phaseFollowsTheOperation() {
        var r = EngineRunner()
        #expect(r.engine.phase == .idle)
        r.run(0.5, hand(.point))
        #expect(r.engine.phase == .aiming)
        r.run(0.4, hand(.pinch))
        #expect(r.engine.phase == .locked)
    }
}
