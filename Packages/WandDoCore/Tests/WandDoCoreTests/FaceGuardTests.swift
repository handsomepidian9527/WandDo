import Foundation
import Testing
@testable import WandDoCore

private let one = [FaceReading(yawDegrees: 5)]

@Suite("FaceGuard：基礎防護")
struct FaceGuardBasicTests {
    @Test func aSingleFrontalFaceKeepsGesturesActive() {
        var g = FaceGuard()
        let verdict = g.ingest(faces: one, now: 0)
        #expect(verdict == .active)
        #expect(g.lastVerdict == nil)
    }

    @Test func noFacePausesAfterTwoConsecutiveChecksNotOne() {
        var g = FaceGuard()
        #expect(g.ingest(faces: [], now: 0) == .active)                  // 眨眼或偏頭一下：先不暫停
        let verdict = g.ingest(faces: [], now: 0.8)
        #expect(verdict == .paused(.noFace))
    }

    @Test func aGoodCheckBetweenTwoBadOnesResetsTheStreak() {
        var g = FaceGuard()
        _ = g.ingest(faces: [], now: 0)
        _ = g.ingest(faces: one, now: 0.8)
        let verdict = g.ingest(faces: [], now: 1.6)
        #expect(verdict == .active)
    }

    @Test func twoFacesPauseWithTheMultiplePeopleReason() {
        var g = FaceGuard()
        _ = g.ingest(faces: one + one, now: 0)
        let state = g.ingest(faces: one + one, now: 0.8)
        #expect(state == .paused(.multipleFaces))
        #expect(FaceGuardReason.multipleFaces.text == "偵測到多人，已暫停手勢")
    }

    @Test func resumesAsSoonAsOneGoodCheckArrives() {
        var g = FaceGuard()
        _ = g.ingest(faces: one + one, now: 0)
        _ = g.ingest(faces: one + one, now: 0.8)
        let verdict = g.ingest(faces: one, now: 1.6)
        #expect(verdict == .active)
    }

    @Test func yawBeyondTheWideBigScreenAngleIsLookingAwayButInsideIsFine() {
        var g = FaceGuard()
        for t in [0.0, 0.8] { _ = g.ingest(faces: [FaceReading(yawDegrees: 44)], now: t) }
        #expect(g.state == .active)                                       // ±45° 以內：看大螢幕側邊也算在用
        for t in [1.6, 2.4] { _ = g.ingest(faces: [FaceReading(yawDegrees: -50)], now: t) }
        #expect(g.state == .paused(.lookingAway))
    }

    @Test func unknownYawIsNotTreatedAsLookingAway() {
        var g = FaceGuard()
        for t in [0.0, 0.8, 1.6] { _ = g.ingest(faces: [FaceReading(yawDegrees: nil)], now: t) }
        #expect(g.state == .active)
    }

    @Test func checksAreRateLimitedToSaveBattery() {
        var g = FaceGuard()
        #expect(g.wantsCheck(now: 0))
        _ = g.ingest(faces: one, now: 0)
        #expect(!g.wantsCheck(now: 0.3))
        #expect(g.wantsCheck(now: 0.8))
    }

    @Test func disablingEverythingMeansNoChecksAndNeverPauses() {
        var c = FaceGuardConfiguration()
        c.basicEnabled = false
        var g = FaceGuard(configuration: c)
        #expect(g.isIdle)
        #expect(!g.wantsCheck(now: 100))
        let verdict = g.ingest(faces: [], now: 0)
        #expect(verdict == .active)
    }

    @Test func withoutTheMacCameraBasicProtectionDoesNotBlockPadOnlyUse() {
        var g = FaceGuard()
        g.noteNoFaceData(now: 0)
        #expect(g.state == .active)
    }
}

@Suite("FaceGuard：本機認主（多角度比對）")
struct FaceGuardOwnerTests {
    private func ownerGuard(threshold: Float = 0.7, samples: Int = 3) -> FaceGuard {
        var c = FaceGuardConfiguration()
        c.ownerEnabled = true
        c.ownerThreshold = threshold
        var g = FaceGuard(configuration: c)
        g.enrolledSampleCount = samples
        return g
    }

    @Test func theBestOfSeveralSamplesIsUsed() {
        let matcher = FaceOwnerMatcher(threshold: 0.7)
        #expect(FaceOwnerMatcher.bestDistance([1.2, 0.5, 0.9]) == 0.5)
        #expect(matcher.isOwner(distances: [1.2, 0.5, 0.9]))              // 只要有一個角度夠像
        #expect(!matcher.isOwner(distances: [1.2, 0.95, 0.9]))
        #expect(!matcher.isOwner(distances: []))                           // 沒有樣本：不當成本人
        #expect(!matcher.isOwner(distance: nil))
        #expect(!matcher.isOwner(distance: .nan))
    }

    @Test func looserThresholdAcceptsWhatAStricterOneRejects() {
        #expect(!FaceOwnerMatcher(threshold: 0.5).isOwner(distance: 0.6))
        #expect(FaceOwnerMatcher(threshold: 0.8).isOwner(distance: 0.6))
    }

    @Test func aNonOwnerFaceIsIgnoredAndTheOwnerIsAccepted() {
        var g = ownerGuard()
        for t in [0.0, 0.8] { _ = g.ingest(faces: [FaceReading(yawDegrees: 0, ownerDistance: 1.1)], now: t) }
        #expect(g.state == .paused(.notOwner))
        let verdict = g.ingest(faces: [FaceReading(yawDegrees: 0, ownerDistance: 0.4)], now: 1.6)
        #expect(verdict == .active)
        #expect(g.lastOwnerDistance == 0.4)
    }

    @Test func aFaceWhoseDistanceCouldNotBeComputedIsNotTheOwner() {
        var g = ownerGuard()
        for t in [0.0, 0.8] { _ = g.ingest(faces: [FaceReading(yawDegrees: 0, ownerDistance: nil)], now: t) }
        #expect(g.state == .paused(.notOwner))
    }

    @Test func ownerModeWithoutEnrolledSamplesDoesNotLockYouOut() {
        var g = ownerGuard(samples: 0)
        #expect(!g.ownerActive)
        for t in [0.0, 0.8] { _ = g.ingest(faces: [FaceReading(yawDegrees: 0, ownerDistance: nil)], now: t) }
        #expect(g.state == .active)
    }

    @Test func ownerModeWithTheMacCameraOffPausesBecauseItCannotVerify() {
        var g = ownerGuard()
        g.noteNoFaceData(now: 0)
        #expect(g.state == .paused(.ownerUnverifiable))
    }

    @Test func multiplePeopleStillPauseEvenIfOneOfThemIsTheOwner() {
        var g = ownerGuard()
        let faces = [FaceReading(yawDegrees: 0, ownerDistance: 0.3), FaceReading(yawDegrees: 0, ownerDistance: 1.0)]
        for t in [0.0, 0.8] { _ = g.ingest(faces: faces, now: t) }
        #expect(g.state == .paused(.multipleFaces))
    }

    @Test func ownerCheckAloneWorksWhenBasicProtectionIsOff() {
        var g = ownerGuard()
        g.configuration.basicEnabled = false
        for t in [0.0, 0.8] { _ = g.ingest(faces: [FaceReading(yawDegrees: 80, ownerDistance: 0.3)], now: t) }
        #expect(g.state == .active)                                       // 轉角不管，只看是不是本人
        #expect(g.needsOwnerDistance(faceCount: 1))
    }
}

@Suite("FaceEnrollment：註冊精靈與儲存")
struct FaceEnrollmentTests {
    @Test func threeAnglesInOrderThenComplete() {
        var e = FaceEnrollment()
        #expect(e.currentStep == .front)
        #expect(e.check(faces: [FaceReading(yawDegrees: 3)]) == .ready)
        let c1 = e.capture(Data([1]))
        #expect(c1)
        #expect(e.currentStep == .mainScreen)
        let c2 = e.capture(Data([2]))
        #expect(c2)
        #expect(e.currentStep == .sideScreen)
        #expect(!e.isComplete)
        let c3 = e.capture(Data([3]))
        #expect(c3)
        #expect(e.isComplete)
        #expect(e.samples == [Data([1]), Data([2]), Data([3])])
        let c4 = e.capture(Data([4]))
        #expect(!c4)                                    // 完成後不再收
    }

    @Test func requiresExactlyOneFaceAndTheRightAngle() {
        var e = FaceEnrollment()
        #expect(e.check(faces: []) == .noFace)
        #expect(e.check(faces: [FaceReading(yawDegrees: 0), FaceReading(yawDegrees: 0)]) == .multipleFaces)
        #expect(e.check(faces: [FaceReading(yawDegrees: 40)]).message != nil)       // 正面那一步頭轉太多
        _ = e.capture(Data([1])); _ = e.capture(Data([2]))
        #expect(e.check(faces: [FaceReading(yawDegrees: 2)]).message == "再把頭轉向側邊一點")   // 側邊那一步還沒轉
        #expect(e.check(faces: [FaceReading(yawDegrees: -30)]) == .ready)           // 左右都可以
    }

    @Test func emptyDataIsRejectedAndResetStartsOver() {
        var e = FaceEnrollment()
        let c0 = e.capture(Data())
        #expect(!c0)
        _ = e.capture(Data([9]))
        e.reset()
        #expect(e.currentStep == .front && e.samples.isEmpty)
    }

    @Test func storeRoundTripsAndDeleteAllClearsEverything() throws {
        let store = InMemoryFaceTemplateStore()
        #expect(try store.load().isEmpty)
        try store.save([Data([1, 2]), Data([3])])
        #expect(try store.load() == [Data([1, 2]), Data([3])])
        try store.deleteAll()
        #expect(try store.load().isEmpty)
    }

    @Test func codecRejectsGarbage() {
        #expect(throws: (any Error).self) { try FaceTemplateCodec.decode(Data([0xFF, 0x00, 0x13])) }
    }
}
