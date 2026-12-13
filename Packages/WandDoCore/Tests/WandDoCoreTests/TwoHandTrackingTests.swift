import CoreGraphics
import Foundation
import Testing
@testable import WandDoCore

// 雙手追蹤：兩隻手看得清楚、角色穩定、忽略區與雙鏡頭選擇。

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

    @Test func preferredChiralityPreventsWrongHandHandoff() {
        // 待機鏡頭先前黏著左手；另一顆鏡頭正在用右手抓視窗並準備交接回來。
        for mode in [HandMode.autoSingle, .twoHand] {
            var s = HandSelector(mode: mode)
            #expect(s.select([at(.point, leftSpot, .left)], now: 0).primary?.chirality == .left)

            s.rolesLocked = false
            s.preferredChirality = .right
            // 只看得到左手時，不可把左手當成主手接手。
            #expect(s.select([at(.point, leftSpot, .left)], now: 0.1).primary == nil)
            // 右手一進入視野，立刻鎖定右手而不是原本黏著的左手。
            let handedOff = s.select([at(.point, leftSpot, .left), at(.pinch, rightSpot, .right, confidence: 0.7)], now: 0.2)
            #expect(handedOff.primary?.chirality == .right)
        }
    }
}

@Suite("雙手追蹤：忽略區")
struct TwoHandIgnoreZoneTests {
    private let region = ActiveTrackingRegion.default

    @Test func restingHandsCannotWakeTrackingButRaisedHandsHaveMargin() {
        var selector = HandSelector(mode: .twoHand)
        for (i, y) in [0.75, 0.65, 0.55, 0.55, 0.52, 0.57, 0.59].enumerated() {
            let h = palmHand(.fist, at: CGPoint(x: 0.5, y: y))
            let result = selector.select([h], region: region, now: Double(i) * 0.05)
            #expect(result.count == ((4...5).contains(i) ? 1 : 0))
        }
    }

    @Test func aNewHandReachingIntoTheKeyboardAreaIsExcludedWithAReason() {
        var s = HandSelector(mode: .twoHand)
        let typing = HandObservation(chirality: .left, posture: .other, pointTip: CGPoint(x: 0.3, y: 0.85),
                                     pinchPoint: CGPoint(x: 0.3, y: 0.85), palmCenter: CGPoint(x: 0.3, y: 0.7), confidence: 0.9)
        let r = s.select([palmHand(.point, at: rightSpot), typing], region: region, now: 0)
        #expect(r.count == 1)                                              // 打字的手仍然擋掉
        #expect(s.report.seen == 2 && s.report.usable == 1)
        #expect(s.report.hands.contains { $0.exclusion == .ignoreZone(.bottom) })
    }

    @Test func aTrackedHandIsNotDroppedWhenOnlyItsFingertipDipsIntoTheZone() {
        var s = HandSelector(mode: .twoHand)
        let up = palmHand(.pinch, at: CGPoint(x: 0.35, y: 0.51), chirality: .left)
        _ = s.select([palmHand(.pinch, at: rightSpot), up], region: region, now: 0)
        var dipped = up
        dipped.pointTip.y = 0.8                                            // 指尖碰到下方邊界
        dipped.pinchPoint.y = 0.78
        dipped.palmCenter.y = 0.56                                         // 手掌略過邊界，但在遲滯範圍內
        #expect(s.select([palmHand(.pinch, at: rightSpot), dipped], region: region, now: 0.03).count == 2)
        var down = dipped
        down.palmCenter.y = 0.85                                           // 手掌明顯進入鍵盤區：才放掉
        #expect(s.select([palmHand(.pinch, at: rightSpot), down], region: region, now: 0.06).count == 1)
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
