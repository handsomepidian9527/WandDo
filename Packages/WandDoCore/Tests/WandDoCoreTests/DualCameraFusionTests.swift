import CoreGraphics
import Foundation
import Testing
@testable import WandDoCore

@Suite("DualCameraFusion")
struct DualCameraFusionTests {
    private func reading(_ confidence: Float, at p: CGPoint = CGPoint(x: 0.5, y: 0.5), time: TimeInterval) -> DualCameraFusion.Reading {
        DualCameraFusion.Reading(selection: HandSelection(primary: hand(.point, at: p, confidence: confidence)), time: time)
    }

    @Test func singleSourceDrivesTheOrb() {
        var f = DualCameraFusion()
        let out = f.update(mac: reading(0.8, time: 0), pad: nil, now: 0)
        #expect(out.source == .mac)
        #expect(out.selection.primary != nil)
        var g = DualCameraFusion()
        let padOnly = g.update(mac: nil, pad: reading(0.6, time: 0), now: 0)
        #expect(padOnly.source == .pad)
    }

    @Test func noHandAnywhereMeansNoSource() {
        var f = DualCameraFusion()
        _ = f.update(mac: reading(0.8, time: 0), pad: nil, now: 0)
        let out = f.update(mac: nil, pad: nil, now: 1)
        #expect(out.source == nil)
        #expect(out.selection.primary == nil)
    }

    @Test func aSlightlyBetterOtherSourceDoesNotTakeOver() {
        var f = DualCameraFusion()
        var t = 0.0
        _ = f.update(mac: reading(0.80, time: t), pad: nil, now: t)    // Mac 先成為負責的一端
        for _ in 0..<60 {                                          // 2 秒，pad 只高 0.1（< 門檻 0.15）
            t += 1.0 / 30
            _ = f.update(mac: reading(0.80, time: t), pad: reading(0.90, time: t), now: t)
        }
        #expect(f.activeSource == .mac)
    }

    @Test func aClearlyBetterSourceMustLeadForTheDwellTimeFirst() {
        var f = DualCameraFusion()
        var t = 0.0
        _ = f.update(mac: reading(0.5, time: t), pad: nil, now: t)
        // pad 領先 0.35，但只持續 0.2 秒（< dwell 0.3）→ 不切換
        for _ in 0..<6 {
            t += 1.0 / 30
            _ = f.update(mac: reading(0.5, time: t), pad: reading(0.85, time: t), now: t)
        }
        #expect(f.activeSource == .mac)
        // 再持續到超過 dwell 與 minimumHold → 切換
        for _ in 0..<30 {
            t += 1.0 / 30
            _ = f.update(mac: reading(0.5, time: t), pad: reading(0.85, time: t), now: t)
        }
        #expect(f.activeSource == .pad)
    }

    @Test func aFlickeringChallengerNeverSwitches() {
        var f = DualCameraFusion()
        var t = 0.0
        _ = f.update(mac: reading(0.7, time: t), pad: nil, now: t)
        for i in 0..<90 {                                          // pad 的信心度忽高忽低，每 0.2 秒翻一次
            t += 1.0 / 30
            let padScore: Float = (i / 6) % 2 == 0 ? 0.95 : 0.6
            _ = f.update(mac: reading(0.7, time: t), pad: reading(padScore, time: t), now: t)
        }
        #expect(f.activeSource == .mac)
    }

    @Test func minimumHoldPreventsPingPong() {
        var f = DualCameraFusion()
        var t = 0.0
        _ = f.update(mac: reading(0.4, time: t), pad: nil, now: t)
        var switchedAt: TimeInterval?
        for _ in 0..<40 {
            t += 1.0 / 30
            _ = f.update(mac: reading(0.4, time: t), pad: reading(0.9, time: t), now: t)
            if f.activeSource == .pad, switchedAt == nil { switchedAt = t }
        }
        let flipTime = try! #require(switchedAt)
        #expect(f.activeSource == .pad)
        // 在切換的當下立刻反過來：mac 變好，但在 minimumHold（0.6 秒）內不能再切回去
        t = flipTime
        while t - flipTime < 0.5 {
            t += 1.0 / 30
            _ = f.update(mac: reading(0.95, time: t), pad: reading(0.3, time: t), now: t)
        }
        #expect(f.activeSource == .pad)
    }

    @Test func occludedActiveSourceHandsOverImmediately() {
        var f = DualCameraFusion()
        var t = 0.0
        for _ in 0..<10 { t += 1.0 / 30; _ = f.update(mac: reading(0.9, time: t), pad: reading(0.5, time: t), now: t) }
        #expect(f.activeSource == .mac)
        // Mac 鏡頭的資料停了（手被擋住）：超過 stale 時間後，iPad 立刻接管，不需要等 dwell
        let lastMacTime = t
        while t - lastMacTime < 0.3 {
            t += 1.0 / 30
            _ = f.update(mac: reading(0.9, time: lastMacTime), pad: reading(0.5, time: t), now: t)
        }
        #expect(f.activeSource == .pad)
    }

    @Test func takeoverIsBlendedSoTheOrbDoesNotJump() {
        var f = DualCameraFusion()
        var t = 0.0
        let macPoint = CGPoint(x: 0.3, y: 0.3), padPoint = CGPoint(x: 0.6, y: 0.5)
        var last: CGPoint = .zero
        for _ in 0..<10 {
            t += 1.0 / 30
            last = f.update(mac: reading(0.9, at: macPoint, time: t), pad: nil, now: t).selection.primary!.pointTip
        }
        #expect(last == macPoint)
        // Mac 的手消失，iPad 接管（座標差很大）
        let lostAt = t
        var firstTakeover: CGPoint?
        var final: CGPoint = .zero
        for _ in 0..<30 {
            t += 1.0 / 30
            let out = f.update(mac: reading(0.9, at: macPoint, time: lostAt), pad: reading(0.9, at: padPoint, time: t), now: t)
            if out.source == .pad, firstTakeover == nil { firstTakeover = out.selection.primary?.pointTip }
            if let p = out.selection.primary?.pointTip, out.source == .pad { final = p }
        }
        let first = try! #require(firstTakeover)
        #expect(hypot(first.x - macPoint.x, first.y - macPoint.y) < hypot(padPoint.x - macPoint.x, padPoint.y - macPoint.y) * 0.5)   // 一開始還靠近舊位置
        #expect(abs(final.x - padPoint.x) < 1e-9 && abs(final.y - padPoint.y) < 1e-9)                                                // 混合結束後完全是新位置
    }

    @Test func secondaryHandPassesThroughUntouched() {
        var f = DualCameraFusion()
        let second = hand(.pinch, at: CGPoint(x: 0.1, y: 0.1), chirality: .left)
        let r = DualCameraFusion.Reading(selection: HandSelection(primary: hand(.point), secondary: second), time: 0)
        let out = f.update(mac: r, pad: nil, now: 0)
        #expect(out.selection.secondary == second)
    }
}
