import CoreGraphics
import Testing
@testable import WandDoCore

@Suite("臉部重疊忽略")
struct FaceOverlapIgnoreTests {
    let filter = FaceOverlapIgnore()
    let face = CGRect(x: 0.2, y: 0.4, width: 0.2, height: 0.3)

    func sample(_ palm: CGPoint, wrist: CGPoint? = nil) -> HandObservation {
        HandObservation(chirality: .right, posture: .other, pointTip: palm, pinchPoint: palm,
                        palmCenter: palm, confidence: 1, wrist: wrist)
    }

    @Test func chinAndCheeksAreProtected() {
        #expect(filter.ignores(sample(CGPoint(x: 0.7, y: 0.64)), faces: [face]))
        #expect(filter.ignores(sample(CGPoint(x: 0.59, y: 0.4)), faces: [face]))
        #expect(filter.ignores(sample(CGPoint(x: 0.81, y: 0.4)), faces: [face]))
    }

    @Test func wristInsideAlsoBlocksAndOutsideDoesNot() {
        #expect(filter.ignores(sample(CGPoint(x: 0.4, y: 0.4), wrist: CGPoint(x: 0.7, y: 0.5)), faces: [face]))
        #expect(!filter.ignores(sample(CGPoint(x: 0.4, y: 0.2), wrist: CGPoint(x: 0.4, y: 0.3)), faces: [face]))
        #expect(!filter.ignores(sample(CGPoint(x: 0.7, y: 0.4)), faces: []))
    }

    @Test func expansionCanBeConfigured() {
        var custom = filter
        custom.chinExpansion = 0
        #expect(!custom.ignores(sample(CGPoint(x: 0.7, y: 0.64)), faces: [face]))
    }

    @Test func fingertipsTouchingEyeOrForeheadAreaAreIgnored() {
        let eyeRubHand = HandObservation(
            chirality: .right, posture: .pinch,
            pointTip: CGPoint(x: 0.7, y: 0.28),
            pinchPoint: CGPoint(x: 0.7, y: 0.28),
            palmCenter: CGPoint(x: 0.7, y: 0.72),
            confidence: 1,
            wrist: CGPoint(x: 0.7, y: 0.80)
        )
        #expect(filter.ignores(eyeRubHand, faces: [face]))
    }
}
