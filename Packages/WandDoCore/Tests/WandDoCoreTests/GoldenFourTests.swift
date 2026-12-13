import CoreGraphics
import Foundation
import Testing
@testable import WandDoCore

private let right = CGPoint(x: 0.6, y: 0.4)
private let left = CGPoint(x: 0.4, y: 0.4)

private func hand(_ posture: HandPosture, _ p: CGPoint = right, side: Chirality = .right, keyJoints: Float? = nil) -> HandObservation {
    palmHand(posture, at: p, chirality: side, keyJoints: keyJoints)
}

private func twoHandConfig() -> GestureEngineConfiguration {
    var c = GestureEngineConfiguration()
    c.twoHandEnabled = true
    return c
}

/// 自然舉手 → 抓取（握拳或捏合）。
private func grabbed(_ configuration: GestureEngineConfiguration = GestureEngineConfiguration(), posture: HandPosture = .fist) -> EngineRunner {
    var r = EngineRunner(configuration: configuration)
    r.run(0.5, hand(.openPalm))
    r.run(0.4, hand(posture))
    return r
}

// MARK: 外掛註冊表

private struct EchoPlugin: WandGesturePlugin {
    var id: String
    var priority: Int
    var engagedAlways = false
    var suppressedFrames = 0
    mutating func update(_ input: GestureInput) -> GestureOutput {
        if input.isSuppressed { suppressedFrames += 1 }
        return GestureOutput(commands: input.isSuppressed ? [] : [.cancel], engaged: engagedAlways)
    }
    mutating func reset() { suppressedFrames = 0 }
}

@Suite("WandGesturePlugin：註冊表")
struct PluginRegistryTests {
    @Test func pluginsRunInPriorityOrderAndSameIDReplaces() {
        var registry = GesturePluginRegistry([EchoPlugin(id: "low", priority: 1), EchoPlugin(id: "high", priority: 9)])
        #expect(registry.ids == ["high", "low"])
        registry.register(EchoPlugin(id: "low", priority: 20))
        #expect(registry.ids == ["low", "high"])
        #expect(registry.plugins.count == 2)
        registry.unregister(id: "high")
        #expect(registry.ids == ["low"])
    }

    @Test func anEngagedPluginSuppressesTheLowerOnesOnly() {
        var registry = GesturePluginRegistry([
            EchoPlugin(id: "top", priority: 9), EchoPlugin(id: "mid", priority: 5, engagedAlways: true), EchoPlugin(id: "low", priority: 1),
        ])
        let commands = registry.update(GestureInput(now: 0))
        #expect(commands.count == 2)                       // top 與 mid 有輸出；low 被暫停，沒有輸出
        #expect(registry.engagedID == "mid")
    }

    @Test func theDefaultGoldenFourAreRegistered() {
        let ids = Set(GestureEngine().registry.ids)
        #expect(ids == ["aim", "grabThrow", "twoHandExpand", "palmSwipe", "modalPick"])
    }

    @Test func aCommunityPluginCanBeAddedWithoutTouchingTheEngine() {
        struct Wave: WandGesturePlugin {
            let id = "wave"
            let priority = 5
            mutating func update(_ input: GestureInput) -> GestureOutput {
                input.primary?.stablePosture == .threeFingers ? GestureOutput(commands: [.palmSwipe(.left)]) : .idle
            }
            mutating func reset() {}
        }
        var engine = GestureEngine()
        engine.register(Wave())
        let commands = engine.update(HandSelection(primary: hand(.threeFingers)), now: 1)
        #expect(commands.contains(.palmSwipe(.left)) == false)         // 姿勢要先穩定（防抖）
        var out: [WandCommand] = []
        for i in 1...6 { out += engine.update(HandSelection(primary: hand(.threeFingers)), now: 1 + Double(i) / 30) }
        #expect(out.contains(.palmSwipe(.left)))
    }
}

// MARK: ① 自然舉手瞄準

@Suite("黃金 4 式 ①：自然舉手瞄準")
struct AimGestureTests {
    @Test func aNaturalOpenHandAimsAfterTheEntryDwell() {
        var r = EngineRunner()
        r.run(0.1, hand(.openPalm))
        #expect(r.count(where: \.isAim) == 0)                             // 才 0.1 秒：光球還沒浮現
        r.run(0.3, hand(.openPalm))
        #expect(r.count(where: \.isAim) > 0)
    }

    @Test func pluginAimsAfterFortyMilliseconds() {
        var gesture = AimGesture()
        let primary = GestureHand(observation: hand(.openPalm), stablePosture: .openPalm)
        #expect(gesture.update(GestureInput(now: 1, primary: primary)).commands.isEmpty)
        #expect(gesture.update(GestureInput(now: 1.03, primary: primary)).commands.isEmpty)
        let aimed = gesture.update(GestureInput(now: 1.041, primary: primary))
        #expect(aimed.commands.contains { $0.isAim })
    }

    @Test func grabCanBeginAfterTheSameShortAim() {
        var gesture = GrabThrowGesture()
        let open = GestureHand(observation: hand(.openPalm), stablePosture: .openPalm)
        let fist = GestureHand(observation: hand(.fist), stablePosture: .fist)
        _ = gesture.update(GestureInput(now: 1, primary: open))
        _ = gesture.update(GestureInput(now: 1.041, primary: open))
        let grabbed = gesture.update(GestureInput(now: 1.05, primary: fist))
        #expect(grabbed.commands.contains { $0.isGrabBegan })
    }

    @Test func anyRelaxedPostureAimsNotJustTheSwordPose() {
        for posture in [HandPosture.openPalm, .other, .point, .threeFingers] {
            var r = EngineRunner()
            r.run(0.5, hand(posture))
            #expect(r.count(where: \.isAim) > 0, "\(posture) 應該可以瞄準")
        }
    }

    @Test func aimFollowsThePalmCenter() {
        var r = EngineRunner()
        r.run(0.5, palmHand(.openPalm, at: CGPoint(x: 0.7, y: 0.3)))
        let points = r.commands.compactMap { if case .aim(let p) = $0 { p } else { nil } }
        #expect(points.last == CGPoint(x: 0.7, y: 0.3))
    }

    @Test func aGrabPostureDoesNotMoveTheOrb() {
        var r = EngineRunner()
        r.run(0.5, hand(.openPalm))
        r.run(0.2, hand(.fist))                                           // 姿勢防抖：握拳穩定之後
        r.clearLog()
        r.run(0.5, hand(.fist, CGPoint(x: 0.9, y: 0.1)))
        #expect(r.count(where: \.isAim) == 0)
    }

    @Test func aimLostIsReportedOnceAfterTheHandLeaves() {
        var r = EngineRunner()
        r.run(0.5, hand(.openPalm))
        r.clearLog()
        r.run(0.6, nil)
        #expect(r.count(where: { $0 == .aimLost }) == 1)
    }

    @Test func penModeAimsWithTheGripPointAndPinchStillAims() {
        var c = GestureEngineConfiguration()
        c.aimStyle = .free
        var r = EngineRunner(configuration: c)
        let grip = CGPoint(x: 0.42, y: 0.33)
        r.run(0.5, HandObservation(chirality: .right, posture: .pinch, pointTip: .zero, pinchPoint: grip, palmCenter: right, confidence: 0.9))
        let points = r.commands.compactMap { if case .aim(let p) = $0 { p } else { nil } }
        #expect(points.last == grip)
    }
}

// MARK: ② 抓著拖、鬆手放／甩出

@Suite("黃金 4 式 ②：抓著拖、鬆手放")
struct GrabThrowGestureTests {
    @Test func aFistAfterAimingGrabsAtTheAimedPosition() {
        var r = EngineRunner()
        r.run(0.5, hand(.openPalm))
        r.run(0.4, hand(.fist))
        let begin = r.commands.first { $0.isGrabBegan }
        #expect(begin == .grabBegan(at: right))
        #expect(r.engine.isGrabbing)
    }

    @Test func pinchAlsoGrabs() {
        #expect(grabbed(posture: .pinch).engine.isGrabbing)
    }

    @Test func aGrabPostureWithoutAimingFirstDoesNothing() {
        var r = EngineRunner()
        r.run(1.0, hand(.fist))                                           // 一舉手就是握拳（例如拿著杯子）
        #expect(!r.has(.grabBegan(at: right)))
        #expect(!r.engine.isGrabbing)
    }

    @Test func holdingFollowsThePalmAndReanchorsFirst() {
        var r = grabbed()
        let afterBegin = r.commands.drop { !$0.isGrabBegan }.dropFirst()
        #expect(afterBegin.first?.isGrabReanchor == true)                 // 抓取之後的第一個動作是重新對齊
        r.run(0.3, hand(.fist, CGPoint(x: 0.7, y: 0.5)))
        #expect(r.commands.last == .grabMoved(CGPoint(x: 0.7, y: 0.5)))
    }

    @Test func openingTheHandReleasesAfterTheConfirmTimeAndKeepsTheOpenTime() {
        var r = grabbed()
        r.clearLog()
        r.run(0.1, hand(.openPalm))
        #expect(r.count(where: \.isGrabEnded) == 0)                       // 張開才一下：還不放
        r.run(0.4, hand(.openPalm))
        guard case .grabEnded(.released(let openedAt)) = r.commands.first(where: { $0.isGrabEnded }) else {
            Issue.record("應該放開")
            return
        }
        #expect(openedAt < r.time - 0.2)                                  // 記的是「開始張開」的時間，供判斷放手前的速度
        #expect(!r.engine.isGrabbing)
    }

    @Test func aSingleFrameDropoutDoesNotDropTheWindow() {
        var r = grabbed()
        r.clearLog()
        r.run(1.0 / 30, hand(.other))                                     // 單幀漏判
        r.run(0.3, hand(.fist))
        #expect(r.count(where: \.isGrabEnded) == 0)
        #expect(r.engine.isGrabbing)
    }

    @Test func aLongStretchOfSomeOtherPostureReleasesAfterTheGrace() {
        var r = grabbed()
        r.clearLog()
        r.run(0.2, hand(.other))
        #expect(r.count(where: \.isGrabEnded) == 0)
        r.run(0.5, hand(.other))
        #expect(r.has(.grabEnded(.postureLost)))
    }

    @Test func theWindowFreezesWhileTheHandIsOpening() {
        var r = grabbed()
        r.run(0.2, hand(.openPalm))                                       // 張開穩定（防抖），但還沒到放開的確認時間
        r.clearLog()
        r.run(0.05, hand(.openPalm, CGPoint(x: 0.9, y: 0.2)))              // 張手時手還在動：視窗不跟著跑
        #expect(r.count(where: \.isGrabMoved) == 0)
    }

    @Test func occlusionWithinTheGraceNeverReleasesButLongerDoes() {
        var r = grabbed()
        r.clearLog()
        r.run(1.2, nil)
        #expect(r.count(where: \.isGrabEnded) == 0)
        r.run(0.6, nil)
        #expect(r.has(.grabEnded(.handLost)))
    }

    @Test func theHandReturningAfterAGapReanchorsSoTheWindowDoesNotJump() {
        var r = grabbed()
        r.run(0.6, nil)
        r.clearLog()
        r.run(0.3, hand(.fist, CGPoint(x: 0.2, y: 0.6)))
        #expect(r.commands.first?.isGrabReanchor == true)
    }

    @Test func lowConfidenceFreezesInsteadOfReleasing() {
        var r = grabbed()
        r.clearLog()
        r.run(1.0, palmHand(.fist, at: right, confidence: 0.1))
        #expect(r.count(where: \.isGrabEnded) == 0)
        #expect(r.count(where: { $0 == .uncertain(true) }) == 1)
        #expect(r.count(where: \.isGrabMoved) == 0)
    }

    @Test func grabbingRightAfterReleasingIsRefusedDuringTheCooldown() {
        var r = grabbed()
        r.run(0.5, hand(.openPalm))                                       // 放開
        r.clearLog()
        r.run(0.1, hand(.fist))
        #expect(!r.commands.contains { $0.isGrabBegan })
    }

    @Test func penModeNeverGrabsWithThePureGesture() {
        var c = GestureEngineConfiguration()
        c.aimStyle = .free
        var r = EngineRunner(configuration: c)
        r.run(0.5, hand(.other))
        r.run(0.5, hand(.pinch))                                          // 握筆本身就像捏合
        #expect(!r.commands.contains { $0.isGrabBegan })
    }

    @Test func aPencilSqueezeGrabIsMovedByTheHandAndOpenedToRelease() {
        var c = GestureEngineConfiguration()
        c.aimStyle = .free
        var r = EngineRunner(configuration: c)
        r.run(0.5, hand(.other))
        r.engine.noteExternalGrab(true, now: r.time)
        r.clearLog()
        r.run(0.3, hand(.pinch, CGPoint(x: 0.55, y: 0.45)))
        #expect(r.commands.first?.isGrabReanchor == true)
        #expect(r.count(where: \.isGrabMoved) > 0)
        r.run(0.5, hand(.openPalm))
        #expect(r.commands.contains { $0.isGrabEnded })
    }

    @Test func aPencilGrabWithoutAHandNeverAutoReleases() {
        var c = GestureEngineConfiguration()
        c.aimStyle = .free
        var r = EngineRunner(configuration: c)
        r.engine.noteExternalGrab(true, now: 0)
        r.run(5.0, nil)
        #expect(r.count(where: \.isGrabEnded) == 0)
    }

    @Test func twoHandModeWaitsBrieflyForTheSecondHandBeforeGrabbing() {
        var r = EngineRunner(configuration: twoHandConfig())
        r.run(0.5, hand(.openPalm), secondary: hand(.openPalm, left, side: .left))
        r.run(0.1, hand(.fist), secondary: hand(.openPalm, left, side: .left))
        #expect(!r.commands.contains { $0.isGrabBegan })                  // 還在等
        r.run(0.4, hand(.fist), secondary: hand(.openPalm, left, side: .left))
        #expect(r.commands.contains { $0.isGrabBegan })                   // 另一隻手沒握：是抓取
    }
}

// MARK: ③ 雙手拉開／合攏，外撥散開

@Suite("黃金 4 式 ③：雙手免鎖定縮放")
struct TwoHandExpandGestureTests {
    private func scales(_ r: EngineRunner) -> [Double] {
        r.commands.compactMap { if case .expandScale(let s) = $0 { s } else { nil } }
    }
    private func pair(_ posture: HandPosture, spread: Double, keyJoints: Float? = nil, secondKeyJoints: Float? = nil) -> (HandObservation, HandObservation) {
        (hand(posture, CGPoint(x: 0.5 + spread / 2, y: 0.4), keyJoints: keyJoints),
         hand(posture, CGPoint(x: 0.5 - spread / 2, y: 0.4), side: .left, keyJoints: secondKeyJoints))
    }
    private func ready() -> EngineRunner {
        var r = EngineRunner(configuration: twoHandConfig())
        let open = pair(.openPalm, spread: 0.2)
        r.run(0.5, open.0, secondary: open.1)
        return r
    }

    @Test func bothHandsGrabbingThenPullingApartEnlargesWithoutAnyPriorLock() {
        var r = ready()
        let start = pair(.fist, spread: 0.2)
        r.run(0.4, start.0, secondary: start.1)
        #expect(r.has(.expandBegan))
        #expect(!r.commands.contains { $0.isGrabBegan })                  // 完全沒有「先抓住視窗」
        let wide = pair(.fist, spread: 0.4)
        r.run(0.3, wide.0, secondary: wide.1)
        #expect(abs((scales(r).last ?? 0) - 2) < 0.01)
    }

    @Test func bringingTheHandsTogetherShrinks() {
        var r = ready()
        let start = pair(.pinch, spread: 0.4)
        r.run(0.4, start.0, secondary: start.1)
        let near = pair(.pinch, spread: 0.2)
        r.run(0.3, near.0, secondary: near.1)
        #expect(abs((scales(r).last ?? 0) - 0.5) < 0.01)
    }

    @Test func gesturingWithOpenHandsOrRelaxedHandsNeverResizes() {
        var r = ready()
        for spread in stride(from: 0.2, through: 0.6, by: 0.05) {
            let open = pair(.other, spread: spread)                       // 講話時比畫
            r.run(0.2, open.0, secondary: open.1)
        }
        #expect(!r.has(.expandBegan))
    }

    @Test func releasingEitherHandEndsTheResize() {
        var r = ready()
        let grab = pair(.fist, spread: 0.2)
        r.run(0.4, grab.0, secondary: grab.1)
        r.clearLog()
        let mixed = (hand(.fist, CGPoint(x: 0.6, y: 0.4)), hand(.openPalm, left, side: .left))
        r.run(0.4, mixed.0, secondary: mixed.1)
        #expect(r.count(where: \.isExpandEnded) == 1)
        #expect(!r.engine.isExpanding)
    }

    @Test func expandingMuchLargerCommitsMaximizeAndMuchSmallerCommitsMinimize() {
        var big = ready()
        let a = pair(.fist, spread: 0.2)
        big.run(0.4, a.0, secondary: a.1)
        let wide = pair(.fist, spread: 0.5)
        big.run(0.3, wide.0, secondary: wide.1)
        let wideOpen = pair(.openPalm, spread: 0.5)
        big.run(0.5, wideOpen.0, secondary: wideOpen.1)
        guard case .expandEnded(_, let commit)? = big.commands.last(where: { $0.isExpandEnded }) else { Issue.record("應該結束"); return }
        #expect(commit == .maximize)

        var small = EngineRunner(configuration: twoHandConfig())
        let wideStart = pair(.openPalm, spread: 0.5)
        small.run(0.5, wideStart.0, secondary: wideStart.1)
        let b = pair(.fist, spread: 0.5)
        small.run(0.4, b.0, secondary: b.1)
        let tight = pair(.fist, spread: 0.1)
        small.run(0.3, tight.0, secondary: tight.1)
        let tightOpen = pair(.openPalm, spread: 0.1)
        small.run(0.5, tightOpen.0, secondary: tightOpen.1)
        guard case .expandEnded(_, let commit2)? = small.commands.last(where: { $0.isExpandEnded }) else { Issue.record("應該結束"); return }
        #expect(commit2 == .minimize)
    }

    @Test func aBriefDropoutHoldsTheSizeAndResumesWithoutAJump() {
        var r = ready()
        let a = pair(.fist, spread: 0.2)
        r.run(0.4, a.0, secondary: a.1)
        let b = pair(.fist, spread: 0.3)
        r.run(0.3, b.0, secondary: b.1)
        let before = scales(r).last ?? 0
        #expect(abs(before - 1.5) < 0.01)
        r.clearLog()
        r.run(0.3, hand(.fist, CGPoint(x: 0.65, y: 0.4)))                 // 另一隻手消失 0.3 秒
        #expect(scales(r).isEmpty)
        #expect(r.count(where: \.isExpandEnded) == 0)
        let back = pair(.fist, spread: 0.4)                               // 回來時距離不同
        r.run(1.0 / 30, back.0, secondary: back.1)
        #expect(abs((scales(r).first ?? 0) - before) < 0.01)              // 以目前尺寸重新對齊
    }

    @Test func closeHandsThroughSelectorAndFusionRecoverAfterOcclusion() throws {
        var selector = HandSelector(mode: .twoHand)
        var fusion = DualCameraFusion()
        fusion.configuration.preferTwoHands = true
        var engine = GestureEngine(configuration: twoHandConfig())
        var scales: [Double] = []
        var time = 0.0
        func step(_ spread: Double, hidePrimary: Bool = false) -> HandSelection {
            time += 1.0 / 30
            let (a, b) = pair(.pinch, spread: spread)
            selector.rolesLocked = engine.isExpanding
            let selected = selector.select(hidePrimary ? [b] : [b, a], now: time)
            let out = fusion.update(mac: .init(selection: selected, time: time), pad: nil, now: time)
            for command in engine.update(out.selection, now: time) {
                if case .expandScale(let scale) = command { scales.append(scale) }
                #expect(!command.isExpandEnded && !command.isGrabBegan)
            }
            return selected
        }
        for _ in 0..<12 { _ = step(0.2) }
        #expect(engine.isExpanding)
        let before = try #require(scales.last)
        let count = scales.count
        #expect(step(0.04).count == 2)
        for _ in 0..<8 { #expect(step(0.04, hidePrimary: true).primary == nil) }
        #expect(scales.count == count)
        #expect(step(0.32).primary?.chirality == .right)
        #expect(engine.isExpanding && scales.count == count + 1)
        #expect(abs((scales.last ?? 0) - before) < 0.001)
        for _ in 0..<9 { _ = step(0.4) }
        #expect(abs((scales.last ?? 0) - 1.25) < 0.01)
    }

    @Test func jitterAndOneFrameSpikeCannotTriggerResizeCommit() {
        var r = ready()
        for spread in [0.20, 0.203, 0.199, 0.20, 0.68, 0.201, 0.199] {
            let (a, b) = pair(.fist, spread: spread)
            r.run(spread == 0.20 ? 0.4 : 1.0 / 30, a, secondary: b)
        }
        #expect(r.engine.isExpanding)
        #expect(scales(r).allSatisfy { abs($0 - 1) < 0.001 })
        let (wide, second) = pair(.fist, spread: 0.5)
        r.run(0.4, wide, secondary: second)
        #expect((scales(r).last ?? 0) > 1.8)
        r.run(0.5, wide)
        #expect(r.engine.isExpanding)                                      // 遮擋寬限是 0.6 秒
        r.run(0.2, wide)
        #expect(!r.engine.isExpanding)
        guard case .expandEnded(_, let commit)? = r.commands.last(where: { $0.isExpandEnded }) else {
            Issue.record("遮擋逾時應結束縮放")
            return
        }
        #expect(commit == nil)
    }

    @Test func cameraHandoffRebasesBothPalmsWithoutBlending() {
        var r = ready()
        let (a, b) = pair(.fist, spread: 0.2)
        r.run(0.4, a, secondary: b)
        var f = DualCameraFusion()
        f.configuration.preferTwoHands = true
        _ = f.update(mac: .init(selection: .init(primary: a, secondary: b), time: 0), pad: nil, now: 0)
        let (c, d) = pair(.fist, spread: 0.5)
        let pad = HandSelection(primary: c, secondary: d)
        r.engine.noteSourceChanged()
        r.clearLog()
        for i in 1...12 {
            let t = Double(i) / 30
            let output = f.update(mac: nil, pad: .init(selection: pad, time: t), now: t)
            #expect(output.selection == pad)
            r.run(1.0 / 30, output.selection)
        }
        #expect(r.engine.isExpanding && scales(r).count == 12)
        #expect(scales(r).allSatisfy { abs($0 - 1) < 0.001 })
    }

    @Test func aLongDropoutEndsTheResize() {
        var r = ready()
        let a = pair(.fist, spread: 0.2)
        r.run(0.4, a.0, secondary: a.1)
        r.run(1.0, hand(.fist))
        #expect(r.count(where: \.isExpandEnded) == 1)
    }

    @Test func misclassifiedOpenHandDuringOcclusionCannotReleaseOnRecovery() {
        var r = ready()
        let (a, b) = pair(.pinch, spread: 0.2)
        r.run(0.4, a, secondary: b)
        r.clearLog()
        let blurry = pair(.openPalm, spread: 0.6, secondKeyJoints: 0.1)
        r.run(0.26, a, secondary: blurry.1)
        r.run(1.0 / 30, a, secondary: b)
        #expect(r.engine.isExpanding && scales(r) == [1])
        #expect(!r.commands.contains { $0.isExpandEnded })
    }

    @Test func unclearKeyJointsHoldInsteadOfResizingWildly() {
        var r = ready()
        let a = pair(.fist, spread: 0.2)
        r.run(0.4, a.0, secondary: a.1)
        r.clearLog()
        let blurry = pair(.fist, spread: 0.6, secondKeyJoints: 0.1)       // 平均信心高，但關鍵點看不清楚
        r.run(0.3, blurry.0, secondary: blurry.1)
        #expect(scales(r).isEmpty)
        #expect(r.engine.hint?.contains("看不清楚") == true)
    }

    @Test func handsTooCloseAreExplainedAndDoNotStart() {
        var r = ready()
        let close = pair(.fist, spread: 0.02)
        r.run(0.5, close.0, secondary: close.1)
        #expect(!r.has(.expandBegan))
        #expect(r.engine.hint?.contains("太近") == true)
    }

    @Test func bothOpenPalmsPushingApartOpensMissionControlAndEntersOverview() {
        var r = EngineRunner(configuration: twoHandConfig())
        r.run(0.3, hand(.openPalm, CGPoint(x: 0.55, y: 0.4)), secondary: hand(.openPalm, CGPoint(x: 0.45, y: 0.4), side: .left))
        for i in 1...12 {
            let d = 0.05 + 0.03 * Double(i)
            r.run(1.0 / 30, hand(.openPalm, CGPoint(x: 0.5 + d, y: 0.4)), secondary: hand(.openPalm, CGPoint(x: 0.5 - d, y: 0.4), side: .left))
        }
        #expect(r.has(.missionControl))
        #expect(r.engine.mode == .overview)
    }

    @Test func twoOpenPalmsStayingStillDoNotScatter() {
        var r = EngineRunner(configuration: twoHandConfig())
        r.run(2.0, hand(.openPalm, CGPoint(x: 0.7, y: 0.4)), secondary: hand(.openPalm, CGPoint(x: 0.3, y: 0.4), side: .left))
        #expect(!r.has(.missionControl))
    }

    @Test func singleHandModeNeverExpands() {
        var r = EngineRunner()
        let a = pair(.fist, spread: 0.2)
        r.run(1.0, a.0, secondary: a.1)
        #expect(!r.has(.expandBegan))
    }

    @Test func aGrabInProgressIsSupersededWhenTheSecondHandAlsoGrabs() {
        var r = EngineRunner(configuration: twoHandConfig())
        r.run(0.5, hand(.openPalm))
        r.run(0.5, hand(.fist))                                           // 先單手抓住（另一隻手不在畫面）
        #expect(r.engine.isGrabbing)
        let both = pair(.fist, spread: 0.2)
        r.run(0.4, both.0, secondary: both.1)
        #expect(r.has(.grabEnded(.superseded)))
        #expect(r.has(.expandBegan))
    }
}

// MARK: ④ 單掌橫拂

@Suite("黃金 4 式 ④：單掌橫拂")
struct PalmSwipeGestureTests {
    private func swipeRunner() -> EngineRunner {
        var c = GestureEngineConfiguration()
        c.palmSwipeEnabled = true
        return EngineRunner(configuration: c)
    }

    private func sweep(from x0: Double, to x1: Double, over duration: TimeInterval, posture: HandPosture = .openPalm, into r: inout EngineRunner) {
        let steps = Int((duration * 30).rounded())
        for i in 1...steps {
            let x = x0 + (x1 - x0) * Double(i) / Double(steps)
            r.run(1.0 / 30, hand(posture, CGPoint(x: x, y: 0.4)))
        }
    }

    @Test func disabledByDefaultToAvoidFalseTriggers() {
        var r = EngineRunner()
        r.run(0.4, hand(.openPalm, CGPoint(x: 0.3, y: 0.4)))
        sweep(from: 0.3, to: 0.7, over: 0.3, into: &r)
        #expect(!r.engine.isPalmArmed)
        #expect(r.count(where: \.isSwipe) == 0)
    }

    @Test func aFastOpenPalmSweepSwitchesInThatDirection() {
        var right = swipeRunner()
        right.run(0.4, hand(.openPalm, CGPoint(x: 0.3, y: 0.4)))
        sweep(from: 0.3, to: 0.7, over: 0.3, into: &right)
        #expect(right.has(.palmSwipe(.right)))
        var left = swipeRunner()
        left.run(0.4, hand(.openPalm, CGPoint(x: 0.7, y: 0.4)))
        sweep(from: 0.7, to: 0.3, over: 0.3, into: &left)
        #expect(left.has(.palmSwipe(.left)))
    }

    @Test func curledFingersWithoutOpenPalmStartCannotSwipe() {
        var r = swipeRunner()
        r.run(0.4, hand(.other, CGPoint(x: 0.3, y: 0.4)))
        sweep(from: 0.3, to: 0.65, over: 0.3, posture: .other, into: &r)
        #expect(r.count(where: \.isSwipe) == 0)
    }

    @Test func openPalmStartCanBlurToOtherDuringFastSwipe() {
        var r = swipeRunner()
        r.run(0.2, hand(.openPalm, CGPoint(x: 0.3, y: 0.4)))
        #expect(r.engine.isPalmArmed)
        sweep(from: 0.3, to: 0.65, over: 0.24, posture: .other, into: &r)
        #expect(r.has(.palmSwipe(.right)))
    }

    @Test func pauseBeforeFastSwipeStillTriggersViaSubWindow() {
        var r = swipeRunner()
        // 先張掌停頓 0.3 秒，再快速揮過 0.25（傳統整段平均會被稀釋到 < 0.7）
        r.run(0.3, hand(.openPalm, CGPoint(x: 0.3, y: 0.4)))
        sweep(from: 0.3, to: 0.56, over: 0.18, posture: .openPalm, into: &r)
        #expect(r.has(.palmSwipe(.right)))
    }

    @Test func briefDropoutMidSwipeRecoversWithinGrace() {
        var r = swipeRunner()
        r.run(0.2, hand(.openPalm, CGPoint(x: 0.3, y: 0.4)))
        r.run(0.06, hand(.openPalm, CGPoint(x: 0.4, y: 0.4)))
        // 短暫掉手 0.06 秒（<= 0.08s 容錯）
        r.run(0.06, nil)
        sweep(from: 0.48, to: 0.68, over: 0.12, posture: .other, into: &r)
        #expect(r.has(.palmSwipe(.right)))
    }

    @Test func pinchCannotSwipe() {
        var r = swipeRunner()
        r.run(0.4, hand(.pinch, CGPoint(x: 0.3, y: 0.4)))
        sweep(from: 0.3, to: 0.7, over: 0.3, posture: .pinch, into: &r)
        #expect(r.count(where: \.isSwipe) == 0)
    }

    @Test func slowlyMovingTheHandOnlyAimsAndNeverSwipes() {
        var r = swipeRunner()
        r.run(0.4, hand(.openPalm, CGPoint(x: 0.3, y: 0.4)))
        sweep(from: 0.3, to: 0.7, over: 1.5, into: &r)
        #expect(r.count(where: \.isSwipe) == 0)
        #expect(r.count(where: \.isAim) > 0)
    }

    @Test func aMostlyVerticalSweepIsNotASwipe() {
        var r = swipeRunner()
        r.run(0.4, hand(.openPalm, CGPoint(x: 0.5, y: 0.2)))
        for i in 1...9 { r.run(1.0 / 30, hand(.openPalm, CGPoint(x: 0.5 + 0.01 * Double(i), y: 0.2 + 0.05 * Double(i)))) }
        #expect(r.count(where: \.isSwipe) == 0)
    }

    @Test func aFistOrPinchSweepIsNotASwipe() {
        var r = swipeRunner()
        r.run(0.4, hand(.fist, CGPoint(x: 0.3, y: 0.4)))
        sweep(from: 0.3, to: 0.7, over: 0.3, posture: .fist, into: &r)
        #expect(r.count(where: \.isSwipe) == 0)
    }

    @Test func swipeHasACooldown() {
        var r = swipeRunner()
        r.run(0.4, hand(.openPalm, CGPoint(x: 0.3, y: 0.4)))
        sweep(from: 0.3, to: 0.7, over: 0.3, into: &r)
        sweep(from: 0.7, to: 0.3, over: 0.3, into: &r)
        #expect(r.count(where: \.isSwipe) == 1)
    }

    @Test func aThrowReleaseNeverAlsoSwipesTheDesktop() {
        var r = grabbed()
        r.run(0.5, hand(.openPalm, CGPoint(x: 0.6, y: 0.4)))              // 放開（甩出）
        r.clearLog()
        sweep(from: 0.6, to: 0.95, over: 0.25, into: &r)                  // 手還在快速橫甩
        #expect(r.count(where: \.isSwipe) == 0)
    }

    @Test func swipeIsIgnoredWhileGrabbingAndInTwoHandMode() {
        var grabbing = grabbed()
        grabbing.clearLog()
        sweep(from: 0.3, to: 0.7, over: 0.3, posture: .fist, into: &grabbing)
        #expect(grabbing.count(where: \.isSwipe) == 0)

        var both = EngineRunner(configuration: twoHandConfig())
        both.run(0.4, hand(.openPalm, CGPoint(x: 0.3, y: 0.4)), secondary: hand(.openPalm, CGPoint(x: 0.1, y: 0.4), side: .left))
        for i in 1...9 {
            both.run(1.0 / 30, hand(.openPalm, CGPoint(x: 0.3 + 0.05 * Double(i), y: 0.4)), secondary: hand(.openPalm, CGPoint(x: 0.1, y: 0.4), side: .left))
        }
        #expect(both.count(where: \.isSwipe) == 0)
    }
}

// MARK: 總覽與面板

@Suite("總覽與面板：確認與取消")
struct ModalPickTests {
    private func overview() -> EngineRunner {
        var r = EngineRunner()
        r.run(0.3, hand(.openPalm))
        r.engine.enter(.overview, now: r.time)
        r.clearLog()
        return r
    }

    @Test func graspingAfterTheArmDelayConfirmsAndReturnsToNormal() {
        var r = overview()
        r.run(0.6, hand(.openPalm))
        r.run(0.3, hand(.fist))
        #expect(r.has(.confirm))
        #expect(r.engine.mode == .normal)
    }

    @Test func theGestureThatOpenedItIsNotTakenAsConfirm() {
        var r = EngineRunner()
        r.run(0.3, hand(.fist))
        r.engine.enter(.palette, now: r.time)
        r.clearLog()
        r.run(0.8, hand(.fist))                                           // 還握著拳：要先放開才算
        #expect(!r.has(.confirm))
    }

    @Test func aFastSweepCancels() {
        var r = overview()
        r.run(0.6, hand(.openPalm, CGPoint(x: 0.3, y: 0.4)))
        for i in 1...9 { r.run(1.0 / 30, hand(.openPalm, CGPoint(x: 0.3 + 0.05 * Double(i), y: 0.4))) }
        #expect(r.has(.cancel))
        #expect(r.engine.mode == .normal)
    }

    @Test func timeoutCancels() {
        var r = overview()
        r.run(13, hand(.openPalm))
        #expect(r.has(.cancel))
    }

    @Test func normalGesturesPauseWhileAModalIsOpen() {
        var r = overview()
        r.run(1.0, hand(.fist))
        #expect(!r.commands.contains { $0.isGrabBegan })
    }
}

@Suite("黃金 4 式 ③：雙手縮放起手與遮擋恢復")
struct TwoHandExpandStartTests {
    private func config() -> GestureEngineConfiguration {
        var c = GestureEngineConfiguration()
        c.twoHandEnabled = true
        return c
    }
    private func pair(_ posture: HandPosture, spread: Double) -> (HandObservation, HandObservation) {
        (palmHand(posture, at: CGPoint(x: 0.5 + spread / 2, y: 0.4)),
         palmHand(posture, at: CGPoint(x: 0.5 - spread / 2, y: 0.4), chirality: .left))
    }
    private func scales(_ r: EngineRunner) -> [Double] {
        r.commands.compactMap { if case .expandScale(let s) = $0 { s } else { nil } }
    }
    private func ready() -> EngineRunner {
        var r = EngineRunner(configuration: config())
        let open = pair(.openPalm, spread: 0.2)
        r.run(0.5, open.0, secondary: open.1)
        return r
    }

    @Test func aSingleFrameDistanceDipDuringTheStartDoesNotRestartTheDwell() {
        var r = ready()
        let grab = pair(.fist, spread: 0.2)
        let tooClose = pair(.fist, spread: 0.02)
        r.run(0.17, grab.0, secondary: grab.1)                             // 姿勢穩定，抓握計時開始（還沒到開始縮放）
        r.run(1.0 / 30, tooClose.0, secondary: tooClose.1)                 // 單幀距離略小於門檻
        r.run(0.1, grab.0, secondary: grab.1)
        #expect(r.has(.expandBegan))                                       // 沒有清掉計時，所以很快就開始
    }

    @Test func aSingleFramePostureFlickerDuringTheStartDoesNotRestartTheDwell() {
        var r = ready()
        let grab = pair(.fist, spread: 0.2)
        r.run(0.15, grab.0, secondary: grab.1)
        let other = pair(.other, spread: 0.2)
        r.run(1.0 / 30, other.0, secondary: other.1)
        r.run(0.15, grab.0, secondary: grab.1)
        #expect(r.has(.expandBegan))
    }

    @Test func aLongBreakStillRestartsTheDwell() {
        var r = ready()
        let grab = pair(.fist, spread: 0.2)
        r.run(0.12, grab.0, secondary: grab.1)
        let other = pair(.other, spread: 0.2)
        r.run(0.5, other.0, secondary: other.1)
        r.run(0.05, grab.0, secondary: grab.1)
        #expect(!r.engine.isExpanding)
    }

    @Test func aHandHiddenForHalfASecondResumesWithoutAJumpAndPastTheGraceItEnds() {
        var r = ready()
        let start = pair(.fist, spread: 0.2)
        r.run(0.4, start.0, secondary: start.1)
        let wide = pair(.fist, spread: 0.3)
        r.run(0.3, wide.0, secondary: wide.1)
        let before = scales(r).last ?? 0
        r.clearLog()
        r.run(0.5, wide.0)                                                 // 0.5 秒遮擋：仍在寬限（0.6 秒）內
        #expect(scales(r).isEmpty && r.engine.isExpanding)
        let back = pair(.fist, spread: 0.4)
        r.run(0.25, back.0, secondary: back.1)                             // 副手姿勢要重新穩定約 0.1 秒
        #expect(abs((scales(r).first ?? 0) - before) < 0.01)               // 以目前尺寸重新對齊，不跳
        r.run(0.7, back.0)                                                 // 超過寬限
        #expect(!r.engine.isExpanding)
    }
}
