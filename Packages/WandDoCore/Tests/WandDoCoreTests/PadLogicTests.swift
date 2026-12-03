import CoreGraphics
import Foundation
import Testing
@testable import WandDoCore

@Suite("ReconnectBackoff")
struct ReconnectBackoffTests {
    @Test func doublesUntilCap() {
        var b = ReconnectBackoff()
        let delays = (0..<7).map { _ in b.nextDelay(random: 0.5) }   // 0.5 = 不加抖動
        #expect(delays == [1, 2, 4, 8, 15, 15, 15])
        #expect(b.attempt == 7)
    }

    @Test func resetStartsOver() {
        var b = ReconnectBackoff()
        _ = b.nextDelay(random: 0.5); _ = b.nextDelay(random: 0.5)
        b.reset()
        #expect(b.attempt == 0)
        #expect(b.nextDelay(random: 0.5) == 1)
    }

    @Test func jitterStaysWithinBoundsAndNeverExceedsMax() {
        for random in stride(from: 0.0, through: 1.0, by: 0.1) {
            var b = ReconnectBackoff()
            let first = b.nextDelay(random: random)
            #expect(first >= 0.8 - 1e-9 && first <= 1.2 + 1e-9)
            for _ in 0..<10 { #expect(b.nextDelay(random: random) <= 15) }
        }
    }
}

@Suite("PencilCoordinateMapper")
struct PencilCoordinateMapperTests {
    private let display = CGRect(x: -2560, y: 100, width: 2560, height: 1600)   // 負座標副螢幕，16:10

    @Test func videoRectLetterboxesWideVideoInSquareView() {
        let rect = PencilCoordinateMapper.videoRect(videoSize: CGSize(width: 2000, height: 1000), in: CGRect(x: 0, y: 0, width: 1000, height: 1000))
        #expect(rect == CGRect(x: 0, y: 250, width: 1000, height: 500))
    }

    @Test func videoRectPillarboxesTallVideoInWideView() {
        let rect = PencilCoordinateMapper.videoRect(videoSize: CGSize(width: 1000, height: 2000), in: CGRect(x: 0, y: 0, width: 1000, height: 500))
        #expect(rect == CGRect(x: 375, y: 0, width: 250, height: 500))
    }

    @Test func emptyInputsGiveZeroRect() {
        #expect(PencilCoordinateMapper.videoRect(videoSize: .zero, in: CGRect(x: 0, y: 0, width: 10, height: 10)) == .zero)
        #expect(PencilCoordinateMapper.videoRect(videoSize: CGSize(width: 1, height: 1), in: .zero) == .zero)
    }

    @Test func centerMapsToDisplayCenterIgnoringBlackBars() throws {
        // 2:1 影片放進 1000x1000：影像在 y 250...750
        let rect = CGRect(x: 0, y: 250, width: 1000, height: 500)
        let m = try #require(PencilCoordinateMapper.map(viewPoint: CGPoint(x: 500, y: 500), videoRect: rect, displayBounds: display))
        #expect(m.normalized == CGPoint(x: 0.5, y: 0.5))
        #expect(m.quartz == CGPoint(x: display.midX, y: display.midY))
        #expect(m.isInsideVideo)
    }

    @Test func naiveViewDivisionWouldBeWrongButMapperIsRight() throws {
        let rect = CGRect(x: 0, y: 250, width: 1000, height: 500)
        // 影像上緣：視圖 y=250 → 正規化 0；如果用整個視圖除，會得到 0.25（偏移）
        let top = try #require(PencilCoordinateMapper.map(viewPoint: CGPoint(x: 0, y: 250), videoRect: rect, displayBounds: display))
        #expect(top.normalized.y == 0)
        #expect(top.quartz.y == display.minY)
        let quarter = try #require(PencilCoordinateMapper.map(viewPoint: CGPoint(x: 250, y: 375), videoRect: rect, displayBounds: display))
        #expect(quarter.normalized == CGPoint(x: 0.25, y: 0.25))
        #expect(quarter.quartz == CGPoint(x: display.minX + 640, y: display.minY + 400))
    }

    @Test func blackBarPointsAreClampedAndFlagged() throws {
        let rect = CGRect(x: 0, y: 250, width: 1000, height: 500)
        let above = try #require(PencilCoordinateMapper.map(viewPoint: CGPoint(x: 500, y: 100), videoRect: rect, displayBounds: display))
        #expect(!above.isInsideVideo)
        #expect(above.normalized == CGPoint(x: 0.5, y: 0))
        #expect(above.quartz.y == display.minY)
        let beyond = try #require(PencilCoordinateMapper.map(viewPoint: CGPoint(x: 5000, y: 5000), videoRect: rect, displayBounds: display))
        #expect(beyond.normalized == CGPoint(x: 1, y: 1))
        #expect(beyond.quartz == CGPoint(x: display.maxX, y: display.maxY))
    }

    @Test func degenerateRectsReturnNil() {
        #expect(PencilCoordinateMapper.map(viewPoint: .zero, videoRect: .zero, displayBounds: display) == nil)
        #expect(PencilCoordinateMapper.map(viewPoint: .zero, videoRect: CGRect(x: 0, y: 0, width: 1, height: 1), displayBounds: .zero) == nil)
    }
}

@Suite("FlickTracker.peek")
struct FlickPeekTests {
    private func feed(_ tracker: FlickTracker, to end: CGPoint, duration: TimeInterval) -> FlickTracker {
        var t = tracker
        for i in 0...10 {
            let f = Double(i) / 10
            t.record(VelocitySample(time: duration * f, position: CGPoint(x: end.x * f, y: end.y * f)))
        }
        return t
    }

    @Test func peekDetectsWithoutEndingTracking() {
        var base = FlickTracker()
        base.begin()
        let tracker = feed(base, to: CGPoint(x: 100, y: 0), duration: 0.1)
        #expect(tracker.peek()?.action == .snapRight)
        #expect(tracker.peek()?.action == .snapRight)   // 重複呼叫結果相同、不消耗狀態
        #expect(tracker.isTracking)
    }

    @Test func peekIsNilWhenNotTrackingOrTooSlow() {
        var idle = FlickTracker()
        #expect(idle.peek() == nil)
        idle.begin()
        let slow = feed(idle, to: CGPoint(x: 10, y: 0), duration: 0.1)
        #expect(slow.peek() == nil)
    }

    @Test func peekReportsCast() {
        var base = FlickTracker()
        base.begin()
        let tracker = feed(base, to: CGPoint(x: -300, y: 0), duration: 0.1)
        #expect(tracker.peek(castTargets: [.left: 9])?.action == .cast(toDisplay: 9))
    }
}
