import CoreGraphics
import Foundation
import Testing
@testable import WandDoCore

// 這一輪的重點：兩隻手看得清楚、角色穩定，雙手縮放是一個看得懂的連續流程。

private let rightSpot = CGPoint(x: 0.65, y: 0.4)
private let leftSpot = CGPoint(x: 0.35, y: 0.4)

private func at(_ posture: HandPosture, _ p: CGPoint, _ chirality: Chirality?, confidence: Float = 0.9, keyJoints: Float? = nil) -> HandObservation {
    var h = hand(posture, at: p, pinchAt: p, chirality: chirality, confidence: confidence)
    h.keyJointConfidence = keyJoints
    return h
}

@Suite("雙手追蹤：身分與角色")
struct TwoHandIdentityTests {
    @Test func unknownChiralityIsStillUsedInTwoHandModeAndReportedAsPending() {
        var s = HandSelector(mode: .twoHand)
        let result = s.select([at(.point, rightSpot, nil), at(.other, leftSpot, nil)], now: 0)
        #expect(result.count == 2)                                         // 分不出左右，不等於沒有手
        #expect(s.report.seen == 2 && s.report.usable == 2)
        #expect(s.report.hands.allSatisfy { $0.chirality == nil })        // 如實回報「左右待確認」
    }

    @Test func identitySurvivesBriefChiralityDropoutsAndSingleWrongFrames() {
        var s = HandSelector(mode: .twoHand)
        var t = 0.0
        for _ in 0..<10 {                                                   // 先累積身分
            t += 1.0 / 30
            _ = s.select([at(.point, rightSpot, .right), at(.other, leftSpot, .left)], now: t)
        }
        let ids = Set(s.report.hands.map(\.trackID))
        // Vision 幾幀說不出左右，又有一幀把右手說成左手
        for frame in 0..<6 {
            t += 1.0 / 30
            let wrong: Chirality? = frame == 3 ? .left : nil
            _ = s.select([at(.point, rightSpot, wrong), at(.other, leftSpot, nil)], now: t)
            #expect(Set(s.report.hands.map(\.trackID)) == ids)             // 追蹤編號不變
            #expect(s.report.hands.first { $0.role == .primary }?.chirality == .right)
            #expect(s.report.usable == 2)
        }
    }

    @Test func twoHandsLabelledTheSameSideAreBothKeptWhenApart() {
        var s = HandSelector(mode: .twoHand)
        let result = s.select([at(.point, rightSpot, .right), at(.other, leftSpot, .right)], now: 0)
        #expect(result.count == 2)                                         // 以前會依身分去重，只留一隻
    }

    @Test func aDuplicateDetectionOfTheSameHandIsReportedNotSilentlyDropped() {
        var s = HandSelector(mode: .twoHand)
        let result = s.select([at(.point, rightSpot, .right), at(.point, CGPoint(x: 0.66, y: 0.41), .right, confidence: 0.5)], now: 0)
        #expect(result.count == 1)
        #expect(s.report.seen == 2 && s.report.usable == 1)
        #expect(s.report.hands.contains { $0.exclusion == .overlapping })
    }

    @Test func nothingSeenMeansNothingReported() {
        var s = HandSelector(mode: .twoHand)
        _ = s.select([at(.point, rightSpot, .right), at(.other, leftSpot, .left)], now: 0)
        let result = s.select([], now: 0.1)
        #expect(result == .none)                                           // 不憑空補手
        #expect(s.report.seen == 0)
    }

    @Test func rolesNeverSwapWhileLocked() {
        var s = HandSelector(mode: .twoHand)
        _ = s.select([at(.pinch, rightSpot, .right), at(.other, leftSpot, .left)], now: 0)
        s.rolesLocked = true
        var t = 0.0
        for _ in 0..<30 {                                                   // 主手放鬆、另一隻手比劍指 1 秒
            t += 1.0 / 30
            let r = s.select([at(.other, rightSpot, .right), at(.point, leftSpot, .left)], now: t)
            #expect(r.primary?.pointTip == rightSpot)
        }
        // 主手被遮住：回報「沒有主手」，不拿另一隻手頂替（否則視窗會跳到另一隻手）
        let hidden = s.select([at(.point, leftSpot, .left)], now: t + 0.1)
        #expect(hidden.primary == nil)
        #expect(hidden.secondary?.pointTip == leftSpot)
        // 主手回來：還是主手
        #expect(s.select([at(.pinch, rightSpot, .right), at(.point, leftSpot, .left)], now: t + 0.5).primary?.pointTip == rightSpot)
    }

    @Test func unlockedHandoffNeedsTheOtherHandToAimForAMoment() {
        var s = HandSelector(mode: .twoHand)
        _ = s.select([at(.point, rightSpot, .right), at(.other, leftSpot, .left)], now: 0)
        // 一幀的劍指雜訊不會換手
        #expect(s.select([at(.other, rightSpot, .right), at(.point, leftSpot, .left)], now: 0.03).primary?.pointTip == rightSpot)
        #expect(s.select([at(.other, rightSpot, .right), at(.other, leftSpot, .left)], now: 0.06).primary?.pointTip == rightSpot)
        // 持續瞄準超過 0.2 秒才換
        var t = 0.06, switched = false
        for _ in 0..<10 {
            t += 1.0 / 30
            if s.select([at(.other, rightSpot, .right), at(.point, leftSpot, .left)], now: t).primary?.pointTip == leftSpot { switched = true }
        }
        #expect(switched)
    }

    @Test func singleHandModeReportsWhyTheSecondHandIsIgnored() {
        var s = HandSelector(mode: .autoSingle)
        let r = s.select([at(.point, rightSpot, .right), at(.point, leftSpot, .left, confidence: 0.5)], now: 0)
        #expect(r.secondary == nil)
        #expect(s.report.seen == 2 && s.report.usable == 1)
        #expect(s.report.hands.contains { $0.exclusion == .singleHandMode })
    }
}

@Suite("雙手追蹤：忽略區")
struct TwoHandIgnoreZoneTests {
    private let region = ActiveTrackingRegion.default   // 下方 25%

    @Test func aNewHandReachingIntoTheKeyboardAreaIsExcludedWithAReason() {
        var s = HandSelector(mode: .twoHand)
        let typing = HandObservation(chirality: .left, posture: .other, pointTip: CGPoint(x: 0.3, y: 0.85),
                                     pinchPoint: CGPoint(x: 0.3, y: 0.85), palmCenter: CGPoint(x: 0.3, y: 0.7), confidence: 0.9)
        let r = s.select([at(.point, rightSpot, .right), typing], region: region, now: 0)
        #expect(r.count == 1)                                              // 打字的手仍然擋掉
        #expect(s.report.seen == 2 && s.report.usable == 1)
        #expect(s.report.hands.contains { $0.exclusion == .ignoreZone(.bottom) })
    }

    @Test func aTrackedHandIsNotDroppedWhenOnlyItsFingertipDipsIntoTheZone() {
        var s = HandSelector(mode: .twoHand)
        let up = HandObservation(chirality: .left, posture: .pinch, pointTip: CGPoint(x: 0.35, y: 0.6),
                                 pinchPoint: CGPoint(x: 0.35, y: 0.6), palmCenter: CGPoint(x: 0.35, y: 0.7), confidence: 0.9)
        _ = s.select([at(.pinch, rightSpot, .right), up], region: region, now: 0)
        var dipped = up
        dipped.pointTip.y = 0.8                                            // 指尖碰到下方邊界
        dipped.pinchPoint.y = 0.78
        dipped.palmCenter.y = 0.76                                         // 手掌略過邊界，但在遲滯範圍內
        #expect(s.select([at(.pinch, rightSpot, .right), dipped], region: region, now: 0.03).count == 2)
        var down = dipped
        down.palmCenter.y = 0.85                                           // 手掌明顯進入鍵盤區：才放掉
        #expect(s.select([at(.pinch, rightSpot, .right), down], region: region, now: 0.06).count == 1)
    }
}

@Suite("雙手縮放：連續流程")
struct TwoHandResizeFlowTests {
    private var config: HandInteractionConfiguration {
        var c = HandInteractionConfiguration()
        c.twoHandEnabled = true
        return c
    }
    private func right(_ p: HandPosture, x: Double = 0.6, keyJoints: Float? = nil) -> HandObservation {
        at(p, CGPoint(x: x, y: 0.45), .right, keyJoints: keyJoints)
    }
    private func left(_ p: HandPosture, x: Double = 0.4, keyJoints: Float? = nil) -> HandObservation {
        at(p, CGPoint(x: x, y: 0.45), .left, keyJoints: keyJoints)
    }
    private func scales(_ r: EngineRunner) -> [Double] {
        r.events.compactMap { if case .resize(let s) = $0 { s } else { nil } }
    }

    /// 瞄準 → 鎖定 → 放鬆拖曳。
    private func locked() -> EngineRunner {
        var r = EngineRunner(configuration: config)
        r.run(0.5, right(.point))
        r.run(0.4, right(.pinch))
        r.run(0.5, right(.other))
        r.clearLog()
        return r
    }

    @Test func theWholeFlowAimLockJoinPinchResizeEndAndKeepDragging() {
        var r = locked()
        #expect(r.engine.twoHandStatus == .waitingForSecondHand)
        r.run(0.4, right(.other), secondary: left(.other))                  // 第二隻手加入
        #expect(r.engine.twoHandStatus == .ready)
        r.run(0.4, right(.pinch), secondary: left(.pinch))                  // 兩手捏合（0.2 apart）
        #expect(r.has(.resizeBegan))
        if case .resizing = r.engine.twoHandStatus {} else { Issue.record("應該在縮放中") }
        r.run(0.3, right(.pinch, x: 0.7), secondary: left(.pinch, x: 0.3))  // 拉開到 0.4
        #expect(abs((scales(r).last ?? 0) - 2) < 0.01)
        r.run(0.3, right(.pinch, x: 0.7), secondary: left(.other, x: 0.3))  // 放開任一手 → 結束縮放
        #expect(r.has(.resizeEnded))
        #expect(r.engine.isLocked)
        r.clearLog()
        r.run(0.3, right(.other, x: 0.72), secondary: left(.other, x: 0.3)) // 繼續拖曳
        #expect(r.events.contains { $0.isReanchor })
        #expect(r.events.contains { $0.isDrag })
        r.run(0.3, right(.openPalm), secondary: left(.other))               // 張掌放下
        #expect(r.has(.unlock(.openPalm)))
        #expect(r.engine.twoHandStatus == .off)
    }

    @Test func theSecondHandPinchingFirstNeverUnlocks() {
        var r = locked()
        r.run(1.0, right(.other), secondary: left(.pinch))                  // 副手先捏，等多久都不會放開
        #expect(r.count(where: \.isUnlock) == 0)
        r.run(0.4, right(.pinch), secondary: left(.pinch))
        #expect(r.has(.resizeBegan))
        #expect(r.count(where: \.isUnlock) == 0)
    }

    @Test func aBriefSecondHandDropoutHoldsTheSizeAndResumesWithoutAJump() {
        var r = locked()
        r.run(0.4, right(.pinch), secondary: left(.pinch))                  // 0.2
        r.run(0.3, right(.pinch, x: 0.65), secondary: left(.pinch, x: 0.35)) // 0.3 → 1.5×
        let before = scales(r).last ?? 0
        #expect(abs(before - 1.5) < 0.01)
        r.clearLog()
        r.run(0.3, right(.pinch, x: 0.65))                                   // 另一隻手消失 0.3 秒
        #expect(scales(r).isEmpty)                                           // 尺寸維持，不亂動
        #expect(!r.has(.resizeEnded))
        #expect(r.engine.twoHandStatus == .holding)
        #expect(!r.events.contains { $0.isDrag })                            // 也不會趁機拖走視窗
        r.run(1.0 / 30, right(.pinch, x: 0.7), secondary: left(.pinch, x: 0.3)) // 回來時兩手已經是 0.4
        #expect(abs((scales(r).first ?? 0) - before) < 0.01)                // 以目前尺寸重新對齊，沒有跳變
        r.run(0.2, right(.pinch, x: 0.8), secondary: left(.pinch, x: 0.2))   // 0.6 → 1.5 × 0.6/0.4
        #expect(abs((scales(r).last ?? 0) - 2.25) < 0.01)
    }

    @Test func aLongDropoutEndsTheResizeButKeepsTheWindowGrabbed() {
        var r = locked()
        r.run(0.4, right(.pinch), secondary: left(.pinch))
        r.run(1.0, right(.pinch))
        #expect(r.count(where: { $0 == .resizeEnded }) == 1)
        #expect(r.engine.isLocked)
        #expect(r.engine.twoHandStatus == .waitingForSecondHand)
    }

    @Test func unclearKeyJointsOnTheSecondHandHoldInsteadOfResizingWildly() {
        var r = locked()
        r.run(0.4, right(.pinch), secondary: left(.pinch))
        r.clearLog()
        r.run(0.3, right(.pinch, x: 0.9), secondary: left(.pinch, x: 0.1, keyJoints: 0.1))  // 平均信心高，但拇指／食指看不清楚
        #expect(scales(r).isEmpty)
        #expect(r.engine.twoHandStatus == .holding)
    }

    @Test func unclearSecondHandIsReportedBeforeResizing() {
        var r = locked()
        r.run(0.4, right(.other), secondary: left(.other, keyJoints: 0.1))
        #expect(r.engine.twoHandStatus == .secondHandUnclear)
        r.run(0.4, right(.pinch), secondary: left(.pinch, keyJoints: 0.1))
        #expect(!r.has(.resizeBegan))                                        // 看不清楚就不開始
    }

    @Test func handsTooCloseAreExplained() {
        var r = locked()
        r.run(0.4, right(.pinch, x: 0.51), secondary: left(.pinch, x: 0.5))
        #expect(!r.has(.resizeBegan))
        #expect(r.engine.twoHandStatus == .handsTooClose)
    }

    @Test func aCameraSwitchRebasesTheResize() {
        var r = locked()
        r.run(0.4, right(.pinch), secondary: left(.pinch))                  // 0.2
        r.run(0.2, right(.pinch, x: 0.65), secondary: left(.pinch, x: 0.35)) // 1.5×
        r.engine.noteSourceChanged()
        r.clearLog()
        r.run(1.0 / 30, right(.pinch, x: 0.9), secondary: left(.pinch, x: 0.1)) // 另一個鏡頭看到的距離完全不同
        #expect(abs((scales(r).first ?? 0) - 1.5) < 0.01)
    }
}

@Suite("雙鏡頭：雙手完整度")
struct TwoHandFusionTests {
    private var config: DualCameraFusion.Configuration {
        var c = DualCameraFusion.Configuration()
        c.preferTwoHands = true
        return c
    }
    private func two(_ confidence: Float, time: TimeInterval) -> DualCameraFusion.Reading {
        .init(selection: HandSelection(primary: at(.pinch, rightSpot, .right, confidence: confidence),
                                       secondary: at(.pinch, leftSpot, .left, confidence: confidence)), time: time)
    }
    private func one(_ confidence: Float, time: TimeInterval) -> DualCameraFusion.Reading {
        .init(selection: HandSelection(primary: at(.pinch, CGPoint(x: 0.5, y: 0.5), .right, confidence: confidence)), time: time)
    }

    @Test func aStableTwoHandSourceIsNotReplacedByAMoreConfidentOneHandSource() {
        var f = DualCameraFusion(configuration: config)
        var t = 0.0
        _ = f.update(mac: two(0.6, time: t), pad: nil, now: t)
        for _ in 0..<60 {
            t += 1.0 / 30
            let out = f.update(mac: two(0.6, time: t), pad: one(0.99, time: t), now: t)
            #expect(out.selection.count == 2)
        }
        #expect(f.activeSource == .mac)
    }

    @Test func aTwoHandSourceTakesOverFromAOneHandSourceAfterTheDwell() {
        var f = DualCameraFusion(configuration: config)
        var t = 0.0
        _ = f.update(mac: one(0.9, time: t), pad: nil, now: t)
        for _ in 0..<5 {
            t += 1.0 / 30
            _ = f.update(mac: one(0.9, time: t), pad: two(0.6, time: t), now: t)
        }
        #expect(f.activeSource == .mac)                                      // 不會一幀就跳
        for _ in 0..<30 {
            t += 1.0 / 30
            _ = f.update(mac: one(0.9, time: t), pad: two(0.6, time: t), now: t)
        }
        #expect(f.activeSource == .pad)
    }

    @Test func bothHandsAlwaysComeFromTheSameCamera() {
        var f = DualCameraFusion(configuration: config)
        let pad = two(0.8, time: 0)
        let out = f.update(mac: one(0.8, time: 0), pad: pad, now: 0)
        let source = out.source == .pad ? pad.selection : one(0.8, time: 0).selection
        #expect(out.selection.secondary == source.secondary)               // 副手與主手來自同一端
    }

    @Test func aHiddenPrimaryWithTheSecondHandStillVisibleKeepsTheSource() {
        var f = DualCameraFusion(configuration: config)
        var t = 0.0
        _ = f.update(mac: two(0.8, time: t), pad: nil, now: t)
        t += 1.0 / 30
        let hidden = DualCameraFusion.Reading(selection: HandSelection(primary: nil, secondary: at(.pinch, leftSpot, .left)), time: t)
        let out = f.update(mac: hidden, pad: one(0.9, time: t), now: t)
        #expect(out.source == .mac)
        #expect(out.selection.primary == nil && out.selection.secondary != nil)
    }
}
