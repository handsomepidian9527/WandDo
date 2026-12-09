import CoreGraphics
import Foundation
import Testing
@testable import WandDoCore

private func display(_ id: DisplayID, _ bounds: CGRect, primary: Bool = false) -> DisplayInfo {
    DisplayInfo(id: id, name: "D\(id)", bounds: bounds, visibleBounds: bounds, backingScale: 2, isPrimary: primary)
}

@Suite("QuartzGeometry")
struct QuartzGeometryTests {

    @Test func appKitToQuartzOnPrimary() {
        // 主螢幕 1920x1080，選單列 25pt：AppKit visibleFrame = (0, 0, 1920, 1055)
        let visible = CGRect(x: 0, y: 0, width: 1920, height: 1055)
        let q = QuartzGeometry.quartzRect(fromAppKit: visible, primaryHeight: 1080)
        #expect(q == CGRect(x: 0, y: 25, width: 1920, height: 1055))
    }

    @Test func secondaryAbovePrimaryHasNegativeQuartzY() {
        // AppKit：副螢幕在主螢幕上方 → frame.y = 1080
        let appKit = CGRect(x: 0, y: 1080, width: 1920, height: 1080)
        let q = QuartzGeometry.quartzRect(fromAppKit: appKit, primaryHeight: 1080)
        #expect(q == CGRect(x: 0, y: -1080, width: 1920, height: 1080))
    }

    @Test func secondaryToLeftHasNegativeQuartzX() {
        let appKit = CGRect(x: -1280, y: 100, width: 1280, height: 800)
        let q = QuartzGeometry.quartzRect(fromAppKit: appKit, primaryHeight: 1080)
        #expect(q == CGRect(x: -1280, y: 180, width: 1280, height: 800))
    }

    @Test func conversionIsInvolution() {
        let rect = CGRect(x: -300, y: 40, width: 640, height: 480)
        let back = QuartzGeometry.appKitRect(
            fromQuartz: QuartzGeometry.quartzRect(fromAppKit: rect, primaryHeight: 900),
            primaryHeight: 900
        )
        #expect(back == rect)
        let p = CGPoint(x: 10, y: 20)
        #expect(QuartzGeometry.appKitPoint(
            fromQuartz: QuartzGeometry.quartzPoint(fromAppKit: p, primaryHeight: 900), primaryHeight: 900) == p)
    }

    @Test func displayLookup() {
        let primary = display(1, CGRect(x: 0, y: 0, width: 1920, height: 1080), primary: true)
        let left = display(2, CGRect(x: -1280, y: 0, width: 1280, height: 800))
        let all = [primary, left]

        #expect(QuartzGeometry.display(containing: CGPoint(x: -1, y: 10), in: all)?.id == 2)
        #expect(QuartzGeometry.display(containing: CGPoint(x: 0, y: 10), in: all)?.id == 1)  // 邊界左閉右開
        #expect(QuartzGeometry.display(containing: CGPoint(x: 5000, y: 0), in: all) == nil)
        #expect(QuartzGeometry.nearestDisplay(to: CGPoint(x: 5000, y: 0), in: all)?.id == 1)
        #expect(QuartzGeometry.nearestDisplay(to: CGPoint(x: -2000, y: 0), in: all)?.id == 2)
        #expect(QuartzGeometry.unionBounds(of: all) == CGRect(x: -1280, y: 0, width: 3200, height: 1080))
        #expect(QuartzGeometry.unionBounds(of: []) == nil)
    }

    @Test func displayMostlyContainingStraddlingWindow() {
        let a = display(1, CGRect(x: 0, y: 0, width: 1000, height: 800))
        let b = display(2, CGRect(x: 1000, y: 0, width: 1000, height: 800))
        let window = CGRect(x: 900, y: 100, width: 400, height: 300)  // 100 在 a、300 在 b
        #expect(QuartzGeometry.display(mostlyContaining: window, in: [a, b])?.id == 2)
    }

    @Test func neighborDisplaysPerDirection() {
        let center = display(1, CGRect(x: 0, y: 0, width: 1000, height: 800), primary: true)
        let right = display(2, CGRect(x: 1000, y: 0, width: 1000, height: 800))
        let above = display(3, CGRect(x: 0, y: -800, width: 1000, height: 800))
        let farRight = display(4, CGRect(x: 2000, y: 0, width: 1000, height: 800))
        let n = QuartzGeometry.neighborDisplays(of: 1, in: [center, right, above, farRight])
        #expect(n[.right] == 2)   // 同方向取最近
        #expect(n[.up] == 3)
        #expect(n[.left] == nil)
        #expect(n[.down] == nil)
        #expect(QuartzGeometry.neighborDisplays(of: 99, in: [center]).isEmpty)
    }

    @Test func snapFrames() {
        let v = CGRect(x: 100, y: 25, width: 1000, height: 775)
        #expect(QuartzGeometry.snapFrame(for: .snapLeft, in: v) == CGRect(x: 100, y: 25, width: 500, height: 775))
        #expect(QuartzGeometry.snapFrame(for: .snapRight, in: v) == CGRect(x: 600, y: 25, width: 500, height: 775))
        #expect(QuartzGeometry.snapFrame(for: .maximize, in: v) == v)
        #expect(QuartzGeometry.snapFrame(for: .minimize, in: v) == nil)
        #expect(QuartzGeometry.snapFrame(for: .cast(toDisplay: 2), in: v) == nil)
    }

    @Test func castFrameCentersAndShrinks() {
        let target = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let small = QuartzGeometry.castFrame(for: CGRect(x: 5000, y: 5000, width: 400, height: 200), to: target)
        #expect(small == CGRect(x: 300, y: 200, width: 400, height: 200))

        let big = QuartzGeometry.castFrame(for: CGRect(x: 0, y: 0, width: 2560, height: 1440), to: target)
        #expect(big == target)
    }

    @Test func movePlanIsSizePositionSizeAndShrinksFirst() {
        // 6K 螢幕上的大視窗，拋到 1180x820 的 iPad 虛擬螢幕
        let target = CGRect(x: 3000, y: 0, width: 1180, height: 820)
        let desired = CGRect(x: 3000, y: 0, width: 3000, height: 1600)
        let plan = WindowMovePlan(desiredFrame: desired, targetBounds: target)

        #expect(plan.steps == [
            .setSize(CGSize(width: 1180, height: 820)),
            .setPosition(CGPoint(x: 3000, y: 0)),
            .setSize(CGSize(width: 1180, height: 820)),
        ])
        #expect(plan.finalFrame == target)
    }

    @Test func movePlanKeepsFrameInsideTarget() {
        let target = CGRect(x: -1280, y: 0, width: 1280, height: 800)
        let plan = WindowMovePlan(
            desiredFrame: CGRect(x: -100, y: 700, width: 400, height: 300), targetBounds: target
        )
        #expect(plan.finalFrame == CGRect(x: -400, y: 500, width: 400, height: 300))
        if case .setPosition(let p) = plan.steps[1] {
            #expect(p == plan.finalFrame.origin)
        } else {
            Issue.record("第二步必須是 setPosition")
        }
    }

    @Test func approximateEqualityUsesTolerance() {
        let a = CGRect(x: 100, y: 100, width: 500, height: 400)
        #expect(QuartzGeometry.approximatelyEqual(a, CGRect(x: 102, y: 98, width: 502, height: 398)))
        #expect(!QuartzGeometry.approximatelyEqual(a, CGRect(x: 103, y: 100, width: 500, height: 400)))
    }
}

@Suite("WindowMatcher")
struct WindowMatcherTests {

    @Test func matchesByFrameWithinTolerance() {
        let cg = [
            CGWindowEntry(id: 10, pid: 1, frame: CGRect(x: 0, y: 0, width: 800, height: 600)),
            CGWindowEntry(id: 11, pid: 2, frame: CGRect(x: 50, y: 50, width: 300, height: 300)),
        ]
        let ax = [
            AXWindowEntry(index: 0, pid: 2, frame: CGRect(x: 51, y: 49, width: 301, height: 299)),
            AXWindowEntry(index: 1, pid: 1, frame: CGRect(x: 1, y: 1, width: 799, height: 601)),
        ]
        #expect(WindowMatcher.match(cgWindows: cg, axWindows: ax) == [10: 1, 11: 0])
    }

    @Test func identicalFramesConsumeInOrderOnePerWindow() {
        let frame = CGRect(x: 0, y: 0, width: 500, height: 500)
        let cg = [
            CGWindowEntry(id: 1, pid: 7, frame: frame),
            CGWindowEntry(id: 2, pid: 7, frame: frame),
            CGWindowEntry(id: 3, pid: 7, frame: frame),
        ]
        let ax = [
            AXWindowEntry(index: 0, pid: 7, frame: frame),
            AXWindowEntry(index: 1, pid: 7, frame: frame),
        ]
        let result = WindowMatcher.match(cgWindows: cg, axWindows: ax)
        #expect(result == [1: 0, 2: 1])   // 第三個沒有可配對的 AX 視窗
    }

    @Test func differentPIDNeverMatches() {
        let frame = CGRect(x: 0, y: 0, width: 500, height: 500)
        let result = WindowMatcher.match(
            cgWindows: [CGWindowEntry(id: 1, pid: 1, frame: frame)],
            axWindows: [AXWindowEntry(index: 0, pid: 2, frame: frame)]
        )
        #expect(result.isEmpty)
    }
}

@Suite("ViewportMapper")
struct ViewportMapperTests {

    @Test func rejectsEmptySizes() {
        #expect(ViewportMapper(source: .zero, viewSize: CGSize(width: 100, height: 100)) == nil)
        #expect(ViewportMapper(source: CGRect(x: 0, y: 0, width: 10, height: 10), viewSize: .zero) == nil)
    }

    @Test func exactAspectFillsView() throws {
        // 2560x1600 → 1280x800（同比例）
        let m = try #require(ViewportMapper(
            source: CGRect(x: 3000, y: -200, width: 2560, height: 1600),
            viewSize: CGSize(width: 1280, height: 800)))
        #expect(m.fittedRect == CGRect(x: 0, y: 0, width: 1280, height: 800))
        #expect(m.scale == 0.5)
        #expect(m.toSource(CGPoint(x: 640, y: 400)) == CGPoint(x: 4280, y: 600))
        #expect(m.toView(CGPoint(x: 4280, y: 600)) == CGPoint(x: 640, y: 400))
    }

    @Test func letterboxedAndRoundTrip() throws {
        // 1920x1080 放進 1000x1000：上下黑邊，內容 1000x562.5，置中於 y=218.75
        let m = try #require(ViewportMapper(
            source: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
            viewSize: CGSize(width: 1000, height: 1000)))
        #expect(abs(m.fittedRect.height - 562.5) < 1e-9)
        #expect(abs(m.fittedRect.minY - 218.75) < 1e-9)

        let src = CGPoint(x: -960, y: 540)
        let view = m.toView(src)
        #expect(abs(view.x - 500) < 1e-9 && abs(view.y - 500) < 1e-9)
        let back = try #require(m.toSource(view, clamped: false))
        #expect(abs(back.x - src.x) < 1e-9 && abs(back.y - src.y) < 1e-9)
    }

    @Test func pointsInLetterboxAreClampedOrRejected() throws {
        let m = try #require(ViewportMapper(
            source: CGRect(x: 0, y: 0, width: 1000, height: 500),
            viewSize: CGSize(width: 500, height: 500)))
        // 內容佔 y 125...375；y=10 在上方黑邊
        #expect(m.toSource(CGPoint(x: 250, y: 10), clamped: false) == nil)
        #expect(m.toSource(CGPoint(x: 250, y: 10), clamped: true) == CGPoint(x: 500, y: 0))
        #expect(m.toSource(CGPoint(x: 9999, y: 9999), clamped: true) == CGPoint(x: 1000, y: 500))
    }

    @Test func rectMappingRoundTrip() throws {
        let m = try #require(ViewportMapper(
            source: CGRect(x: 0, y: -1080, width: 3840, height: 2160),
            viewSize: CGSize(width: 960, height: 540)))
        let r = CGRect(x: 100, y: -500, width: 800, height: 600)
        let viewRect = m.toView(r)
        #expect(viewRect == CGRect(x: 25, y: 145, width: 200, height: 150))
        #expect(m.toSource(viewRect) == r)
    }
}

@Suite("Edge targets")
struct EdgeTargetTests {
    @Test func previewsMatchSnapFrames() {
        let screen = display(1, CGRect(x: 0, y: 0, width: 1000, height: 800))
        let left = QuartzGeometry.edgeTarget(at: CGPoint(x: 4, y: 400), displays: [screen])
        #expect(left?.action == .snapLeft)
        #expect(left?.frame == CGRect(x: 0, y: 0, width: 500, height: 800))
        let top = QuartzGeometry.edgeTarget(at: CGPoint(x: 500, y: 4), displays: [screen])
        #expect(top?.action == .maximize)
        #expect(top?.frame == screen.visibleBounds)
        #expect(QuartzGeometry.edgeTarget(at: CGPoint(x: 500, y: 400), displays: [screen]) == nil)
    }

    @Test func crossingUsesTouchingOverlapOnly() {
        let main = display(1, CGRect(x: 0, y: 0, width: 1000, height: 800))
        let side = display(2, CGRect(x: 1000, y: 200, width: 800, height: 400))
        let screens = [main, side]
        #expect(QuartzGeometry.edgeTarget(at: CGPoint(x: 990, y: 300), displays: screens)?.action == .cast(toDisplay: 2))
        #expect(QuartzGeometry.edgeTarget(at: CGPoint(x: 990, y: 100), displays: screens)?.action == .snapRight)
        #expect(QuartzGeometry.display(containing: CGPoint(x: 1001, y: 300), in: screens)?.id == 2)
    }
}

@Suite("Low latency defaults")
struct LowLatencyDefaultsTests {
    @Test func gestureThresholds() {
        #expect(AimGesture.Configuration().entryDwell == 0.04)
        let grab = GrabThrowGesture.Configuration()
        #expect(grab.pairingDelay == 0.04)
        #expect(grab.openConfirm == 0.06)
        #expect(grab.glitchGrace == 0.15)
        #expect(grab.cooldown == 0.15)
        #expect(OneEuroFilter().beta == 24)
    }
}
