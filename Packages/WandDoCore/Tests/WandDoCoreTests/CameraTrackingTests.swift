import CoreGraphics
import Foundation
import Testing
@testable import WandDoCore

@Suite("OneEuroFilter")
struct OneEuroFilterTests {
    @Test func firstSampleIsReturnedUnchanged() {
        var f = OneEuroFilter()
        let first = f.filter(0.42, at: 0)
        #expect(first == 0.42)
    }

    @Test func constantInputStaysConstant() {
        var f = OneEuroFilter()
        var out = 0.0
        for i in 0..<60 { out = f.filter(0.7, at: Double(i) / 30) }
        #expect(abs(out - 0.7) < 1e-9)
    }

    @Test func suppressesJitterWhileStationary() {
        // 手靜止在 0.5，量測有 ±0.01 的抖動。
        var f = OneEuroFilter()
        var raw: [Double] = [], smoothed: [Double] = []
        for i in 0..<120 {
            let noisy = 0.5 + (i % 2 == 0 ? 0.01 : -0.01)
            raw.append(noisy)
            smoothed.append(f.filter(noisy, at: Double(i) / 30))
        }
        func spread(_ v: [Double]) -> Double { (v.max() ?? 0) - (v.min() ?? 0) }
        #expect(spread(Array(smoothed.suffix(60))) < spread(Array(raw.suffix(60))) * 0.3)
    }

    @Test func followsFastMovementWithLittleLag() {
        // 0.3 秒內從 0 掃到 1。高 beta 的濾波器終點誤差要明顯小於純低通（beta = 0）。
        func lastError(beta: Double) -> Double {
            var f = OneEuroFilter(minCutoff: 1.2, beta: beta)
            var out = 0.0
            let steps = 10
            for i in 0...steps { out = f.filter(Double(i) / Double(steps), at: Double(i) * 0.03) }
            return abs(1 - out)
        }
        #expect(lastError(beta: 12) < lastError(beta: 0) * 0.6)
        #expect(lastError(beta: 12) < 0.25)
    }

    @Test func resetForgetsHistory() {
        var f = OneEuroFilter()
        _ = f.filter(0, at: 0); _ = f.filter(0.1, at: 0.03)
        f.reset()
        let afterReset = f.filter(0.9, at: 5)
        #expect(afterReset == 0.9)
    }

    @Test func twoDimensionalFilterIsPerAxis() {
        var f = OneEuroFilter2D()
        let first = f.filter(CGPoint(x: 0.2, y: 0.8), at: 0)
        #expect(first == CGPoint(x: 0.2, y: 0.8))
        var tuned = OneEuroFilter2D()
        tuned.minCutoff = 3; tuned.beta = 1
        #expect(tuned.minCutoff == 3 && tuned.beta == 1)
    }

    @Test func zeroOrHugeTimeStepsDoNotProduceNaN() {
        var f = OneEuroFilter()
        _ = f.filter(0.1, at: 1)
        let sameTime = f.filter(0.2, at: 1)
        let afterGap = f.filter(0.9, at: 100)
        #expect(sameTime.isFinite && afterGap.isFinite)
    }
}

@Suite("CameraPointMapper")
struct CameraPointMapperTests {
    @Test func centerOfFrameIsCenterOfScreen() {
        let p = CameraPointMapper.screenPoint(visionPoint: CGPoint(x: 0.5, y: 0.5))
        #expect(abs(p.x - 0.5) < 1e-9 && abs(p.y - 0.5) < 1e-9)
    }

    @Test func horizontalAxisIsMirrored() {
        // 影像裡的手在左邊（x 小）＝ 使用者的手在右邊 → 螢幕右側
        let imageLeft = CameraPointMapper.screenPoint(visionPoint: CGPoint(x: 0.2, y: 0.5))
        let imageRight = CameraPointMapper.screenPoint(visionPoint: CGPoint(x: 0.8, y: 0.5))
        #expect(imageLeft.x > 0.9)
        #expect(imageRight.x < 0.1)
        // 關閉鏡射則相反
        #expect(CameraPointMapper.screenPoint(visionPoint: CGPoint(x: 0.2, y: 0.5), mirrored: false).x < 0.1)
    }

    @Test func verticalAxisIsFlippedFromVision() {
        // Vision 原點在左下：y 大 = 畫面上方 = 螢幕上方（座標小）
        let up = CameraPointMapper.screenPoint(visionPoint: CGPoint(x: 0.5, y: 0.8))
        let down = CameraPointMapper.screenPoint(visionPoint: CGPoint(x: 0.5, y: 0.2))
        #expect(up.y < down.y)
        #expect(abs(up.y - 0) < 1e-9)        // 0.8 → 0.2（由上而下）→ 區域上緣
        #expect(abs(down.y - 1) < 1e-9)
    }

    @Test func activeRegionStretchesToFullScreenAndClamps() {
        let region = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let corner = CameraPointMapper.screenPoint(visionPoint: CGPoint(x: 0.75, y: 0.75), activeRegion: region)
        #expect(abs(corner.x - 0) < 1e-9 && abs(corner.y - 0) < 1e-9)     // 鏡射後 x=0.25、由上而下 y=0.25
        let outside = CameraPointMapper.screenPoint(visionPoint: CGPoint(x: 0, y: 1), activeRegion: region)
        #expect(outside == CGPoint(x: 1, y: 0))
    }

    @Test func degenerateRegionFallsBackToFullFrame() {
        let p = CameraPointMapper.screenPoint(visionPoint: CGPoint(x: 0.25, y: 0.5), activeRegion: .zero)
        #expect(abs(p.x - 0.75) < 1e-9 && abs(p.y - 0.5) < 1e-9)
    }

    @Test func quartzMappingSupportsNegativeOrigins() {
        let union = CGRect(x: -2560, y: -300, width: 4480, height: 1600)
        #expect(CameraPointMapper.quartzPoint(normalized: .zero, in: union) == CGPoint(x: -2560, y: -300))
        #expect(CameraPointMapper.quartzPoint(normalized: CGPoint(x: 1, y: 1), in: union) == CGPoint(x: 1920, y: 1300))
        #expect(CameraPointMapper.quartzPoint(normalized: CGPoint(x: 0.5, y: 0.5), in: union) == CGPoint(x: -320, y: 500))
    }
}

@Suite("WandPointSelector")
struct WandPointSelectorTests {
    typealias J = WandPointSelector.Joint

    @Test func usesPinchCenterWhenBothFingersAreConfident() {
        let p = WandPointSelector.select(indexTip: J(point: CGPoint(x: 0.4, y: 0.6), confidence: 0.9),
                                         thumbTip: J(point: CGPoint(x: 0.5, y: 0.4), confidence: 0.8))
        #expect(p == CGPoint(x: 0.45, y: 0.5))
    }

    @Test func fallsBackToTheConfidentFinger() {
        let low = J(point: CGPoint(x: 0.9, y: 0.9), confidence: 0.1)
        let good = J(point: CGPoint(x: 0.3, y: 0.3), confidence: 0.7)
        #expect(WandPointSelector.select(indexTip: good, thumbTip: low) == CGPoint(x: 0.3, y: 0.3))
        #expect(WandPointSelector.select(indexTip: low, thumbTip: good) == CGPoint(x: 0.3, y: 0.3))
        #expect(WandPointSelector.select(indexTip: good, thumbTip: nil) == CGPoint(x: 0.3, y: 0.3))
    }

    @Test func returnsNilWhenNothingIsConfident() {
        let low = J(point: .zero, confidence: 0.05)
        #expect(WandPointSelector.select(indexTip: low, thumbTip: low) == nil)
        #expect(WandPointSelector.select(indexTip: nil, thumbTip: nil) == nil)
    }
}

@Suite("WindowDragSession & RateLimiter")
struct DragTests {
    @Test func windowKeepsItsOffsetFromThePointer() {
        let frame = CGRect(x: 100, y: 200, width: 800, height: 600)
        let drag = WindowDragSession(windowFrame: frame, grabPoint: CGPoint(x: 150, y: 230))
        #expect(drag.grabOffset == CGSize(width: 50, height: 30))
        #expect(drag.origin(for: CGPoint(x: 150, y: 230)) == frame.origin)             // 沒動 = 原位
        #expect(drag.frame(for: CGPoint(x: -1000, y: 40)) == CGRect(x: -1050, y: 10, width: 800, height: 600))   // 拖到負座標螢幕
    }

    @Test func grabPointOutsideWindowIsClamped() {
        let frame = CGRect(x: 100, y: 100, width: 400, height: 300)
        let drag = WindowDragSession(windowFrame: frame, grabPoint: CGPoint(x: 9000, y: -50))
        #expect(drag.grabOffset == CGSize(width: 400, height: 0))
        #expect(drag.origin(for: CGPoint(x: 9000, y: -50)) == CGPoint(x: 8600, y: -50))
    }

    @Test func rateLimiterCapsFrequency() {
        var limiter = RateLimiter(hertz: 50)    // 20ms
        let fired = [0.0, 0.010, 0.019, 0.020, 0.030].map { limiter.shouldFire(at: $0) }
        #expect(fired == [true, false, false, true, false])
        limiter.reset()
        let afterReset = limiter.shouldFire(at: 0.031)
        #expect(afterReset)
    }

    @Test func zeroHertzNeverThrottles() {
        var limiter = RateLimiter(hertz: 0)
        let fired = [limiter.shouldFire(at: 0), limiter.shouldFire(at: 0)]
        #expect(fired == [true, true])
    }
}
