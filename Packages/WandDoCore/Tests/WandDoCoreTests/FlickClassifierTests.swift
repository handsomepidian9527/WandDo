import CoreGraphics
import Foundation
import Testing
@testable import WandDoCore

/// 產生等間隔的直線樣本。
private func line(
    from start: CGPoint, to end: CGPoint, duration: TimeInterval, steps: Int = 10, startTime: TimeInterval = 0
) -> [VelocitySample] {
    (0...steps).map { i in
        let t = Double(i) / Double(steps)
        return VelocitySample(
            time: startTime + duration * t,
            position: CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
        )
    }
}

private func buffer(_ samples: [VelocitySample]) -> VelocityRingBuffer {
    var b = VelocityRingBuffer(capacity: 64)
    samples.forEach { b.append($0) }
    return b
}

@Suite("VelocityRingBuffer")
struct RingBufferTests {

    @Test func overwritesOldestWhenFull() {
        var b = VelocityRingBuffer(capacity: 3)
        for i in 1...5 { b.append(VelocitySample(time: Double(i), position: CGPoint(x: i, y: 0))) }
        #expect(b.count == 3)
        #expect(b.allSamples.map(\.time) == [3, 4, 5])
        #expect(b.last?.time == 5)
    }

    @Test func dropsNonMonotonicSamples() {
        var b = VelocityRingBuffer(capacity: 4)
        b.append(VelocitySample(time: 1, position: .zero))
        b.append(VelocitySample(time: 1, position: .zero))
        b.append(VelocitySample(time: 0.5, position: .zero))
        #expect(b.count == 1)
    }

    @Test func recentSamplesAnchoredAtLastSample() {
        var b = VelocityRingBuffer(capacity: 16)
        for ms in stride(from: 0, through: 300, by: 20) {
            b.append(VelocitySample(time: Double(ms) / 1000, position: CGPoint(x: ms, y: 0)))
        }
        let recent = b.recentSamples(window: 0.1)
        #expect(recent.first?.time == 0.2)
        #expect(recent.last?.time == 0.3)
        #expect(recent.count == 6)
    }

    @Test func removeAllResets() {
        var b = VelocityRingBuffer(capacity: 4)
        b.append(VelocitySample(time: 1, position: .zero))
        b.removeAll()
        #expect(b.isEmpty && b.last == nil && b.recentSamples(window: 1).isEmpty)
        b.append(VelocitySample(time: 0.1, position: .zero))  // 清空後時間基準可重新開始
        #expect(b.count == 1)
    }
}

@Suite("FlickClassifier")
struct FlickClassifierTests {

    @Test func emptyOrSingleSampleIsNone() {
        #expect(FlickClassifier.classify(buffer: VelocityRingBuffer()) == nil)
        #expect(FlickClassifier.classify(buffer: buffer([VelocitySample(time: 0, position: .zero)])) == nil)
    }

    @Test func fourDirectionsMapToSnapActions() throws {
        let origin = CGPoint(x: 500, y: 400)
        let cases: [(CGPoint, FlickDirection, WindowAction)] = [
            (CGPoint(x: 600, y: 400), .right, .snapRight),   // 1000/s
            (CGPoint(x: 400, y: 400), .left, .snapLeft),
            (CGPoint(x: 500, y: 300), .up, .maximize),       // y 變小 = 向上
            (CGPoint(x: 500, y: 500), .down, .minimize),
        ]
        for (end, direction, action) in cases {
            let r = try #require(FlickClassifier.classify(buffer: buffer(line(from: origin, to: end, duration: 0.1))))
            #expect(r.direction == direction)
            #expect(r.action == action)
            #expect(abs(r.speed - 1000) < 1)
            #expect(abs(r.distance - 100) < 1e-6)
        }
    }

    @Test func slowOrShortMovementIsIgnored() {
        // 速度夠但距離不足
        #expect(FlickClassifier.classify(buffer: buffer(line(from: .zero, to: CGPoint(x: 30, y: 0), duration: 0.02))) == nil)
        // 距離夠但太慢（100pt / 0.3s 落在 0.1s 窗內只有約 33pt）
        #expect(FlickClassifier.classify(buffer: buffer(line(from: .zero, to: CGPoint(x: 100, y: 0), duration: 0.3, steps: 30))) == nil)
    }

    @Test func diagonalIsIgnored() {
        #expect(FlickClassifier.classify(buffer: buffer(line(from: .zero, to: CGPoint(x: 100, y: 100), duration: 0.1))) == nil)
    }

    @Test func fastFlickWithNeighborBecomesCast() throws {
        let b = buffer(line(from: CGPoint(x: 500, y: 400), to: CGPoint(x: 800, y: 400), duration: 0.1))  // 3000/s
        let withTarget = try #require(FlickClassifier.classify(buffer: b, castTargets: [.right: 7]))
        #expect(withTarget.action == .cast(toDisplay: 7))

        // 該方向沒有鄰接螢幕 → 退回一般排版
        let noTarget = try #require(FlickClassifier.classify(buffer: b, castTargets: [.left: 7]))
        #expect(noTarget.action == .snapRight)
    }

    @Test func mediumSpeedNeverCasts() throws {
        let b = buffer(line(from: .zero, to: CGPoint(x: 120, y: 0), duration: 0.1))  // 1200/s < 1800
        let r = try #require(FlickClassifier.classify(buffer: b, castTargets: [.right: 7]))
        #expect(r.action == .snapRight)
    }

    @Test func onlyLast100msCounts() throws {
        // 先慢慢往左 200pt（0...0.5s），最後 100ms 快速往右 → 判為右
        var samples = line(from: CGPoint(x: 500, y: 0), to: CGPoint(x: 300, y: 0), duration: 0.5, steps: 25)
        samples += line(from: CGPoint(x: 300, y: 0), to: CGPoint(x: 420, y: 0), duration: 0.1, steps: 10, startTime: 0.5)
            .dropFirst()
        let r = try #require(FlickClassifier.classify(buffer: buffer(samples)))
        #expect(r.direction == .right)
    }

    @Test func hoverLossAfterFlickStillClassifiesWithinStaleness() throws {
        // 抬筆後最後一筆樣本在 t=0.1，Squeeze 結束在 t=0.3：仍有效
        let b = buffer(line(from: .zero, to: CGPoint(x: 100, y: 0), duration: 0.1))
        let r = FlickClassifier.classify(buffer: b, now: 0.3)
        #expect(r?.action == .snapRight)
    }

    @Test func tooStaleIsIgnored() {
        let b = buffer(line(from: .zero, to: CGPoint(x: 100, y: 0), duration: 0.1))
        #expect(FlickClassifier.classify(buffer: b, now: 0.1 + 0.5) == nil)
        // 不傳 now 則不檢查陳舊度
        #expect(FlickClassifier.classify(buffer: b) != nil)
    }

    @Test func customConfigurationIsRespected() throws {
        var config = FlickConfiguration()
        config.flickSpeed = 2000
        let b = buffer(line(from: .zero, to: CGPoint(x: 100, y: 0), duration: 0.1))  // 1000/s
        #expect(FlickClassifier.classify(buffer: b, configuration: config) == nil)
    }
}

@Suite("FlickTracker")
struct FlickTrackerTests {

    @Test func ignoresSamplesBeforeBegin() {
        var tracker = FlickTracker()
        line(from: .zero, to: CGPoint(x: 100, y: 0), duration: 0.1).forEach { tracker.record($0) }
        #expect(tracker.finish() == nil)
    }

    @Test func squeezeLifecycleProducesResultThenResets() throws {
        var tracker = FlickTracker()
        tracker.begin()
        #expect(tracker.isTracking)
        line(from: .zero, to: CGPoint(x: -100, y: 0), duration: 0.1).forEach { tracker.record($0) }
        let finished = tracker.finish(now: 0.2)
        let r = try #require(finished)
        #expect(r.action == .snapLeft)
        #expect(!tracker.isTracking)
        #expect(tracker.finish() == nil)   // 已重置
    }

    @Test func beginClearsPreviousSamples() {
        var tracker = FlickTracker()
        tracker.begin()
        line(from: .zero, to: CGPoint(x: 100, y: 0), duration: 0.1).forEach { tracker.record($0) }
        tracker.begin()
        #expect(tracker.finish() == nil)
    }

    @Test func cancelDiscards() {
        var tracker = FlickTracker()
        tracker.begin()
        line(from: .zero, to: CGPoint(x: 100, y: 0), duration: 0.1).forEach { tracker.record($0) }
        tracker.cancel()
        #expect(tracker.finish() == nil)
    }

    @Test func castUsesProvidedTargets() throws {
        var tracker = FlickTracker()
        tracker.begin()
        line(from: .zero, to: CGPoint(x: 0, y: -300), duration: 0.1).forEach { tracker.record($0) }
        let finished = tracker.finish(castTargets: [.up: 3])
        let r = try #require(finished)
        #expect(r.action == .cast(toDisplay: 3))
    }
}
