import CoreGraphics
import Foundation
import Testing
@testable import WandDoCore

@Suite("HandGestureClassifier")
struct HandGestureClassifierTests {
    private let classifier = HandGestureClassifier()

    @Test func swordFingerIsIndexAndMiddleTogetherOthersCurled() {
        #expect(classifier.classify(PoseFactory.sword) == .point)
    }

    @Test func indexAndMiddleApartIsNotSword() {
        let apart = PoseFactory.pose(index: .extended, middle: .extended, ring: .curled, little: .curled, together: false)
        #expect(classifier.classify(apart) == .other)
    }

    @Test func singleFingerPointIsNotSword() {
        // 只伸食指不算劍指：避免托下巴、碰鼻子等動作誤觸
        let single = PoseFactory.pose(index: .extended, middle: .curled, ring: .curled, little: .curled)
        #expect(classifier.classify(single) == .other)
    }

    @Test func typingOrRelaxedHandIsOther() {
        let relaxed = PoseFactory.pose(index: .curled, middle: .extended, ring: .curled, little: .extended)
        #expect(classifier.classify(relaxed) == .other)
    }

    @Test func fistAndOpenPalmAndThreeFingers() {
        #expect(classifier.classify(PoseFactory.fist) == .fist)
        #expect(classifier.classify(PoseFactory.openPalm) == .openPalm)
        #expect(classifier.classify(PoseFactory.threeFingers) == .threeFingers)
    }

    @Test func openPalmNeedsTheThumbOut() {
        let thumbTucked = PoseFactory.pose(index: .extended, middle: .extended, ring: .extended, little: .extended, thumb: .tucked, together: false)
        #expect(classifier.classify(thumbTucked) != .openPalm)
    }

    @Test func fourFingersUpIsNotThreeFingers() {
        let four = PoseFactory.pose(index: .extended, middle: .extended, ring: .extended, little: .extended, thumb: .tucked)
        #expect(classifier.classify(four) != .threeFingers)
    }

    @Test func pinchWinsEvenWhenOtherFingersAreExtended() {
        let okSign = PoseFactory.pose(index: .extended, middle: .extended, ring: .extended, little: .extended, thumb: .touchingIndex)
        #expect(classifier.classify(okSign) == .pinch)
        #expect(classifier.classify(PoseFactory.pinch) == .pinch)
    }

    @Test func pinchHasHysteresis() {
        // 拇指與食指相距 0.35 掌長：介於進入（0.28）與離開（0.42）之間
        let borderline = PoseFactory.pose(index: .extended, middle: .curled, ring: .curled, little: .curled, thumb: .nearIndex)
        #expect(classifier.classify(borderline, previous: .other) != .pinch)   // 還沒捏進去
        #expect(classifier.classify(borderline, previous: .pinch) == .pinch)   // 已經捏著就維持
    }

    @Test func missingJointsGiveUnknown() {
        var pose = PoseFactory.sword
        pose.joints[.wrist] = nil
        #expect(classifier.classify(pose) == .unknown)

        var lowConfidence = PoseFactory.sword
        lowConfidence.joints[.middleMCP]?.confidence = 0.05
        #expect(classifier.classify(lowConfidence) == .unknown)
    }

    @Test func aspectRatioCorrectionKeepsResultsConsistent() {
        // Vision 座標依影像正規化：4:3 的影像裡 x 的 0.1 比 y 的 0.1 長。
        // 把整隻手在 x 方向壓成 0.75 倍（模擬 4:3 影像的正規化）後，用 aspectRatio 補正應得到相同結果。
        var squeezed = PoseFactory.sword
        for (k, v) in squeezed.joints { squeezed.joints[k] = HandJointPoint(point: CGPoint(x: v.point.x * 0.75, y: v.point.y), confidence: v.confidence) }
        var config = HandGestureClassifier.Configuration()
        config.aspectRatio = 4.0 / 3.0
        #expect(HandGestureClassifier(configuration: config).classify(squeezed) == .point)
    }
}

@Suite("HandAnalyzer")
struct HandAnalyzerTests {
    @Test func convertsToUserViewSpace() throws {
        let analyzer = HandAnalyzer()
        let pose = PoseFactory.sword                       // Vision 座標：index tip 約 (0.47, 0.7)
        let obs = try #require(analyzer.analyze(pose))
        #expect(obs.posture == .point)
        #expect(abs(obs.pointTip.x - (1 - 0.47)) < 1e-9)   // 鏡射
        #expect(abs(obs.pointTip.y - (1 - 0.7)) < 1e-9)    // 由下而上 → 由上而下
        #expect(obs.chirality == .right)
    }

    @Test func pinchPointIsMidpointOfThumbAndIndex() throws {
        let analyzer = HandAnalyzer(mirrored: false)
        let obs = try #require(analyzer.analyze(PoseFactory.pinch))
        #expect(obs.posture == .pinch)
        #expect(abs(obs.pinchPoint.x - (0.47 + 0.49) / 2) < 1e-9)
    }

    @Test func palmCenterIsBetweenWristAndMiddleKnuckle() throws {
        let obs = try #require(HandAnalyzer(mirrored: false).analyze(PoseFactory.fist))
        #expect(abs(obs.palmCenter.x - 0.5) < 1e-9)
        #expect(abs(obs.palmCenter.y - (1 - 0.3)) < 1e-9)
    }

    @Test func noPalmMeansNoObservation() {
        var pose = PoseFactory.sword
        pose.joints[.wrist] = nil
        #expect(HandAnalyzer().analyze(pose) == nil)
    }
}

@Suite("ActiveTrackingRegion")
struct ActiveTrackingRegionTests {
    @Test func defaultIgnoresBottomQuarterForTheKeyboard() {
        let r = ActiveTrackingRegion.default
        #expect(r.isIgnored(CGPoint(x: 0.5, y: 0.9)))
        #expect(r.isIgnored(CGPoint(x: 0.5, y: 0.76)))
        #expect(!r.isIgnored(CGPoint(x: 0.5, y: 0.5)))
        #expect(!r.isIgnored(CGPoint(x: 0.5, y: 0.75)))   // 邊界上算有效
        #expect(!r.isIgnored(CGPoint(x: 0.0, y: 0.0)))
    }

    @Test func allFourEdgesAreConfigurable() {
        let r = ActiveTrackingRegion(top: 0.1, bottom: 0.2, left: 0.15, right: 0.25)
        #expect(r.activeRect == CGRect(x: 0.15, y: 0.1, width: 0.6, height: 0.7).standardized)
        #expect(r.isIgnored(CGPoint(x: 0.5, y: 0.05)))      // 上
        #expect(r.isIgnored(CGPoint(x: 0.5, y: 0.85)))      // 下
        #expect(r.isIgnored(CGPoint(x: 0.1, y: 0.5)))       // 左
        #expect(r.isIgnored(CGPoint(x: 0.9, y: 0.5)))       // 右
        #expect(!r.isIgnored(CGPoint(x: 0.5, y: 0.5)))
    }

    @Test func handInIgnoreZoneIsIgnoredByPalmOrTip() {
        let region = ActiveTrackingRegion.default
        // 手掌在鍵盤區（打字）
        #expect(region.isIgnored(hand(.point, at: CGPoint(x: 0.5, y: 0.5), palm: CGPoint(x: 0.5, y: 0.85))))
        // 指尖伸進忽略區
        #expect(region.isIgnored(hand(.point, at: CGPoint(x: 0.5, y: 0.9), palm: CGPoint(x: 0.5, y: 0.5))))
        // 都在有效區
        #expect(!region.isIgnored(hand(.point, at: CGPoint(x: 0.5, y: 0.4), palm: CGPoint(x: 0.5, y: 0.55))))
    }

    @Test func clampingKeepsAMinimumActiveArea() {
        let r = ActiveTrackingRegion(top: 0.9, bottom: 0.9, left: 0.9, right: 0.9)
        #expect(r.activeRect.width >= ActiveTrackingRegion.minimumActiveSize - 1e-9)
        #expect(r.activeRect.height >= ActiveTrackingRegion.minimumActiveSize - 1e-9)
        let negative = ActiveTrackingRegion(top: -1, bottom: .nan, left: 5, right: 0)
        #expect(negative.top == 0 && negative.bottom == 0 && negative.left <= 0.9)
    }

    @Test func mappingRegionScalesAroundTheActiveCenter() {
        let r = ActiveTrackingRegion.default.mappingRegion(reach: 0.5)
        let active = ActiveTrackingRegion.default.activeRect
        #expect(abs(r.midX - active.midX) < 1e-9 && abs(r.midY - active.midY) < 1e-9)
        #expect(abs(r.width - active.width * 0.5) < 1e-9)
        #expect(ActiveTrackingRegion.default.mappingRegion(reach: 5) == active)   // 上限 1
    }

    @Test func codableRoundTrip() throws {
        let r = ActiveTrackingRegion(top: 0.05, bottom: 0.3, left: 0.1, right: 0.2)
        let back = try JSONDecoder().decode(ActiveTrackingRegion.self, from: JSONEncoder().encode(r))
        #expect(back == r)
    }
}

@Suite("HandSelector")
struct HandSelectorTests {
    private let right = hand(.point, at: CGPoint(x: 0.7, y: 0.4), chirality: .right, confidence: 0.9)
    private let left = hand(.point, at: CGPoint(x: 0.3, y: 0.4), chirality: .left, confidence: 0.8)

    @Test func rightOnlyIgnoresTheLeftHand() {
        var s = HandSelector(mode: .rightOnly)
        let result = s.select([left, right], now: 0)
        #expect(result.primary?.chirality == .right)
        #expect(result.secondary == nil)
        let onlyLeft = s.select([left], now: 1)
        #expect(onlyLeft.primary == nil)
    }

    @Test func leftOnlyIgnoresTheRightHand() {
        var s = HandSelector(mode: .leftOnly)
        #expect(s.select([right, left], now: 0).primary?.chirality == .left)
        #expect(s.select([right], now: 1).primary == nil)
    }

    @Test func unknownChiralityIsIgnoredInStrictModes() {
        var s = HandSelector(mode: .rightOnly)
        #expect(s.select([hand(.point, chirality: nil)], now: 0).primary == nil)
    }

    @Test func invertChiralitySwapsHands() {
        var s = HandSelector(mode: .rightOnly, invertChirality: true)
        #expect(s.select([left, right], now: 0).primary?.chirality == .right)   // 原本的「左」被視為右
        let picked = s.select([left], now: 1).primary
        #expect(picked?.pointTip == left.pointTip)
    }

    @Test func autoSingleSticksToTheFirstHandAndNeverStealsTheOrb() {
        var s = HandSelector(mode: .autoSingle)
        #expect(s.select([right], now: 0).primary?.chirality == .right)
        // 左手出現，即使信心度更高也不能搶
        let strongLeft = hand(.point, chirality: .left, confidence: 0.99)
        #expect(s.select([right, strongLeft], now: 0.1).primary?.chirality == .right)
        // 右手短暫消失：光球不換到左手
        #expect(s.select([strongLeft], now: 0.4).primary == nil)
        // 右手消失超過黏著時間：才允許換
        #expect(s.select([strongLeft], now: 1.6).primary?.chirality == .left)
    }

    @Test func autoSingleReturnsNoSecondHand() {
        var s = HandSelector(mode: .autoSingle)
        let result = s.select([right, left], now: 0)
        #expect(result.secondary == nil)
    }

    @Test func sameChiralityDuplicatesKeepTheMostConfident() {
        var s = HandSelector(mode: .rightOnly)
        let weak = hand(.point, at: CGPoint(x: 0.1, y: 0.1), chirality: .right, confidence: 0.4)
        let strong = hand(.point, at: CGPoint(x: 0.6, y: 0.4), chirality: .right, confidence: 0.95)
        #expect(s.select([weak, strong], now: 0).primary?.pointTip == strong.pointTip)
    }

    @Test func twoHandModeReturnsBothAndPrefersTheAimingHandAsPrimary() {
        var s = HandSelector(mode: .twoHand)
        let idleRight = hand(.other, at: CGPoint(x: 0.7, y: 0.4), chirality: .right, confidence: 0.95)
        let aimingLeft = hand(.point, at: CGPoint(x: 0.3, y: 0.4), chirality: .left, confidence: 0.7)
        let result = s.select([idleRight, aimingLeft], now: 0)
        #expect(result.primary?.chirality == .left)        // 正在瞄準的手優先，即使信心度較低
        #expect(result.secondary?.chirality == .right)
    }

    @Test func twoHandPrimaryIsStickyWhenBothAreAiming() {
        var s = HandSelector(mode: .twoHand)
        let leftPoint = hand(.point, at: CGPoint(x: 0.3, y: 0.4), chirality: .left, confidence: 0.9)
        #expect(s.select([leftPoint], now: 0).primary?.chirality == .left)
        let rightPoint = hand(.point, at: CGPoint(x: 0.7, y: 0.4), chirality: .right, confidence: 0.9)
        // 右手也比出劍指：主要的手不換，不會在兩隻手之間跳動
        #expect(s.select([leftPoint, rightPoint], now: 0.1).primary?.chirality == .left)
    }

    @Test func switchingModeResetsTheSticky() {
        var s = HandSelector(mode: .autoSingle)
        _ = s.select([right], now: 0)
        s.mode = .leftOnly
        #expect(s.select([left], now: 0.1).primary?.chirality == .left)
    }
}

@Suite("TwoHandResize")
struct TwoHandResizeTests {
    private let base = CGRect(x: 100, y: 100, width: 800, height: 600)
    private let maxSize = CGSize(width: 1920, height: 1080)

    private func resize(start: Double = 0.2) -> TwoHandResize? {
        TwoHandResize(startA: CGPoint(x: 0.4, y: 0.5), startB: CGPoint(x: 0.4 + start, y: 0.5), baseFrame: base, maximumSize: maxSize)
    }

    @Test func pullingApartScalesUpAroundTheCenter() throws {
        let r = try #require(resize())
        let scale = r.scale(a: CGPoint(x: 0.3, y: 0.5), b: CGPoint(x: 0.7, y: 0.5))   // 0.2 → 0.4
        #expect(abs(scale - 2) < 1e-9)
        let f = r.frame(scale: scale)
        #expect(abs(f.width - 1600) < 1e-6)
        #expect(abs(f.height - 1080) < 1e-6)                   // 高度被螢幕限制
        #expect(abs(f.midX - base.midX) < 1e-9 && abs(f.midY - base.midY) < 1e-9)
    }

    @Test func bringingTogetherScalesDownButNotBelowMinimum() throws {
        let r = try #require(resize())
        #expect(abs(r.scale(a: CGPoint(x: 0.45, y: 0.5), b: CGPoint(x: 0.55, y: 0.5)) - 0.5) < 1e-9)
        let tiny = r.frame(scale: 0.25)                          // 800*0.25=200 < 240
        #expect(tiny.width == 240 && tiny.height == 160)
    }

    @Test func scaleIsClamped() throws {
        let r = try #require(resize())
        #expect(r.scale(a: .zero, b: CGPoint(x: 100, y: 0)) == TwoHandResize.maximumScale)
        #expect(r.scale(a: .zero, b: CGPoint(x: 0.0001, y: 0)) == TwoHandResize.minimumScale)
    }

    @Test func tooCloseAtTheStartIsRejected() {
        #expect(TwoHandResize(startA: CGPoint(x: 0.5, y: 0.5), startB: CGPoint(x: 0.51, y: 0.5), baseFrame: base, maximumSize: maxSize) == nil)
        #expect(TwoHandResize(startA: .zero, startB: CGPoint(x: 0.5, y: 0), baseFrame: .zero, maximumSize: maxSize) == nil)
    }

    @Test func aspectRatioWeightsHorizontalDistance() {
        let wide = TwoHandResize.distance(CGPoint(x: 0, y: 0), CGPoint(x: 0.3, y: 0), aspectRatio: 16.0 / 9.0)
        let tall = TwoHandResize.distance(CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 0.3), aspectRatio: 16.0 / 9.0)
        #expect(wide > tall)
    }
}
