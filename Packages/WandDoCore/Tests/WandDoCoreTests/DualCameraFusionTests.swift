import CoreGraphics
import Foundation
import Testing
@testable import WandDoCore

@Suite("DualCameraFusion")
struct DualCameraFusionTests {
    @Test(arguments: [true, false])
    func edgeHandoffWithoutTurningAndNoBounce(padOnRight: Bool) throws {
        let mac = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let pad = CGRect(x: padOnRight ? 1200 : -900, y: 30, width: 900, height: 700)
        let region = ActiveTrackingRegion.default.mappingRegion(reach: 0.8)
        let pair = try #require(DualCameraFusion.HorizontalPair(mac: mac, pad: pad, region: region, minimum: 0.35))
        var fusion = DualCameraFusion()
        func sample(_ t: Double, _ x: Double, _ y: Double, confidence: Float = 0.6) -> CameraSource? {
            func frame(_ u: Double, _ score: Float, yaw: Double) -> DualCameraFusion.Reading {
                let p = CGPoint(x: region.minX + region.width * (padOnRight ? u : 1 - u), y: 0.35)
                return .init(selection: .init(primary: palmHand(.fist, at: p, confidence: score)), time: t,
                             face: FaceSummary(count: 1, area: 0.1, yawDegrees: yaw))
            }
            return fusion.update(mac: frame(x, 0.95, yaw: 0), pad: frame(y, confidence, yaw: 40),
                                 now: t, horizontalPair: pair).source
        }
        #expect(sample(0, 0.5, 0.4) == .mac)
        #expect(sample(0.3, 0.97, 0.02, confidence: 0.1) == .mac)
        #expect(sample(0.45, 0.97, 0.02) == .mac)
        #expect(sample(0.49, 0.88, 0.02) == .mac)
        #expect(sample(0.55, 0.97, 0.02) == .mac)
        #expect(sample(0.67, 0.97, 0.02) == .pad)
        for i in 1...40 { #expect(sample(0.67 + Double(i) / 30, 0.97, 0.03) == .pad) }
        #expect(sample(2.1, 0.96, 0.5) == .pad)
        #expect(sample(2.2, 0.96, 0.02) == .pad)
        #expect(sample(2.32, 0.96, 0.02) == .mac)
        #expect(sample(2.6, 0.97, 0.02) == .mac)
        #expect(DualCameraFusion.HorizontalPair(mac: mac, pad: mac, region: region, minimum: 0.35) == nil)
    }

    @Test func dragKeepsGlobalAnchorAndCanCrossTheSeam() {
        let region = CGRect(x: 0.1, y: 0, width: 0.8, height: 1)
        let p = CGPoint(x: 0.98, y: 0.4)
        #expect(CameraPointMapper.screenPoint(userView: p, region: region).x == 1)
        #expect(CameraPointMapper.screenPoint(userView: p, region: region, allowHorizontalOverflow: true).x > 1)
        let old = CGPoint(x: 1199, y: 300), next = CGPoint(x: 1600, y: 500)
        let alignment = CameraPointMapper.Handoff(pointer: old, mapped: next, now: 0)
        #expect(alignment.position(next, dragging: true, now: 0) == old)
        #expect(alignment.position(next, dragging: true, now: 1) == old)
        #expect(alignment.position(CGPoint(x: 1650, y: 510), dragging: true, now: 2) == CGPoint(x: 1249, y: 310))
        #expect(alignment.position(next, dragging: false, now: 0.25) == next)
    }

    private func reading(_ confidence: Float, at p: CGPoint = CGPoint(x: 0.5, y: 0.5), time: TimeInterval) -> DualCameraFusion.Reading {
        DualCameraFusion.Reading(selection: HandSelection(primary: hand(.point, at: p, confidence: confidence)), time: time)
    }

    @Test func facingWinsOverConfidenceAfterDwellInBothDirections() {
        var f = DualCameraFusion()
        func frame(_ time: Double, _ yaw: Double, _ confidence: Float) -> DualCameraFusion.Reading {
            var r = reading(confidence, time: time)
            r.face = FaceSummary(count: 1, area: 0.08, yawDegrees: yaw)
            return r
        }
        for i in 0...60 {
            let t = Double(i) / 30
            let facePad = (15..<40).contains(i)
            let mac = frame(t, facePad ? -44 : 4, facePad ? 0.99 : 0.52)
            let pad = frame(t, facePad ? 3 : -38, facePad ? 0.52 : 0.99)
            let output = f.update(mac: mac, pad: pad, now: t)
            if i < 23 || i > 51 { #expect(output.source == .mac) }
            if (26...46).contains(i) { #expect(output.source == .pad) }
        }
    }

    @Test func turningWhileHandsAreDownDoesNotReusePreviousScreen() {
        var fusion = DualCameraFusion()
        let front = FaceSummary(count: 1, area: 0.08, yawDegrees: 0)
        let side = FaceSummary(count: 1, area: 0.08, yawDegrees: 42)
        #expect(fusion.update(mac: reading(0.9, time: 0), pad: nil, now: 0).source == .mac)
        for i in 1...15 {
            let t = Double(i) / 30
            let empty = fusion.update(mac: .init(selection: .none, time: t, face: side),
                                      pad: .init(selection: .none, time: t, face: front), now: t)
            #expect(empty.source == nil)
        }
        var mac = reading(0.99, time: 0.55)
        var pad = reading(0.60, time: 0.55)
        mac.face = side
        pad.face = front
        #expect(fusion.update(mac: mac, pad: pad, now: 0.55).source == .pad)
    }

    @Test func absenceAreaStaleAndLegacyFrames() {
        var f = DualCameraFusion()
        var mac = reading(0.96, time: 0)
        var pad = reading(0.6, time: 0)
        mac.face = .init(count: 1, area: 0.04, yawDegrees: 2)
        pad.face = .init(count: 1, area: 0.1, yawDegrees: -4)
        #expect(f.update(mac: mac, pad: pad, now: 0).source == .pad)
        mac.face = .init(count: 0, area: 0)
        pad.selection = .none
        // 面向的 iPad 暫時看不到手，Mac 看得到：由 Mac 接手，不會被面向硬擋。
        let relay = f.update(mac: mac, pad: pad, now: 0.1)
        #expect(relay.source == .mac)
        #expect(relay.selection.primary != nil)
        mac.time = 0.4
        #expect(f.update(mac: mac, pad: pad, now: 0.4).source == .mac)
        #expect(DualCameraFusion.facing(mac: mac.face, pad: nil) == nil)
        #expect(DualCameraFusion.facing(mac: mac.face, pad: pad.face) == .pad)
    }

    @Test func relayAcrossTheMacPadBoundaryNeverDropsTheHand() {
        var f = DualCameraFusion()
        var t = 0.0
        let front = FaceSummary(count: 1, area: 0.08, yawDegrees: 0)
        _ = f.update(mac: .init(selection: .init(primary: hand(.fist)), time: t, face: front), pad: nil, now: t)
        #expect(f.activeSource == .mac)
        // 手拖過邊界：Mac 鏡頭先看不到，iPad 鏡頭看得到；面向資料仍指向 Mac，也要立刻接手。
        var outputs: [DualCameraFusion.Output] = []
        for _ in 0..<12 {
            t += 1.0 / 30
            outputs.append(f.update(mac: .init(selection: .none, time: t, face: front),
                                    pad: .init(selection: .init(primary: hand(.fist)), time: t), now: t))
        }
        #expect(outputs.last?.source == .pad)
        #expect(outputs.allSatisfy { $0.selection.primary != nil || $0.source == .mac })   // 沒有任何一幀「有手卻被擋成沒手」
        #expect(outputs.dropFirst(3).allSatisfy { $0.selection.primary != nil })
    }

    @Test func twoHandsBeatFacingWhenBothCamerasSeeHands() {
        var config = DualCameraFusion.Configuration()
        config.preferTwoHands = true
        var f = DualCameraFusion(configuration: config)
        let front = FaceSummary(count: 1, area: 0.08, yawDegrees: 0)
        let side = FaceSummary(count: 1, area: 0.08, yawDegrees: 40)
        var t = 0.0
        let one = HandSelection(primary: hand(.fist, at: CGPoint(x: 0.5, y: 0.4)))
        let two = HandSelection(primary: hand(.fist, at: CGPoint(x: 0.6, y: 0.4)),
                                secondary: hand(.fist, at: CGPoint(x: 0.4, y: 0.4), chirality: .left))
        for _ in 0..<40 {
            t += 1.0 / 30
            // Mac 面向使用者、只看到一隻手；iPad 較側，卻看到兩隻手。
            _ = f.update(mac: .init(selection: one, time: t, face: front), pad: .init(selection: two, time: t, face: side), now: t)
        }
        #expect(f.activeSource == .pad)
    }

    @Test func facingDecidesOnlyWhenBothSeeTheSameNumberOfHands() {
        var f = DualCameraFusion()
        let front = FaceSummary(count: 1, area: 0.08, yawDegrees: 0)
        let side = FaceSummary(count: 1, area: 0.08, yawDegrees: 40)
        var t = 0.0
        for _ in 0..<40 {
            t += 1.0 / 30
            _ = f.update(mac: .init(selection: .init(primary: hand(.fist, confidence: 0.95)), time: t, face: side),
                         pad: .init(selection: .init(primary: hand(.fist, confidence: 0.7)), time: t, face: front), now: t)
        }
        #expect(f.activeSource == .pad)                                    // 手部信心 Mac 較高，但 iPad 面向使用者
    }

    @Test func streamedDisplayHasItsOwnCoordinateSpace() {
        let a = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let b = CGRect(x: -1000, y: 90, width: 1000, height: 700)
        let displays = [DisplayInfo(id: 1, name: "Mac", bounds: a, visibleBounds: a, backingScale: 2, isPrimary: true),
                        DisplayInfo(id: 2, name: "Pad", bounds: b, visibleBounds: b, backingScale: 2, isPrimary: false)]
        func bounds(_ source: CameraSource, _ active: Bool, _ preference: DisplayID? = nil) -> CGRect {
            CameraPointMapper.trackingBounds(source: source, displays: displays, streamedID: 2, macPreference: preference, padActive: active)
        }
        #expect(bounds(.mac, true) == a)
        #expect(bounds(.mac, false) == a.union(b))
        #expect(bounds(.mac, false, 2) == b)
        let center = CameraPointMapper.quartzPoint(normalized: CGPoint(x: 0.5, y: 0.5), in: bounds(.pad, true, 1))
        #expect(center == CGPoint(x: -500, y: 440))
    }

    @Test func frontalPadPreservesLocalOwnerAndMultipleFaceChecks() {
        var config = FaceGuardConfiguration()
        config.pauseAfterBadChecks = 1
        var guardLogic = FaceGuard(configuration: config)
        let pad = FaceSummary(count: 1, area: 0.08, yawDegrees: -4)
        let side = FaceReading(yawDegrees: 65)
        #expect(guardLogic.ingest(faces: [side], now: 0, padFace: pad) == .active)
        #expect(guardLogic.ingest(faces: [side, side], now: 1, padFace: pad) == .paused(.multipleFaces))
        #expect(guardLogic.ingest(faces: [], now: 2, padFace: pad) == .active)
        guardLogic.configuration.ownerEnabled = true
        guardLogic.enrolledSampleCount = 1
        #expect(guardLogic.ingest(faces: [side], now: 3, padFace: pad) == .paused(.notOwner))
        #expect(guardLogic.ingest(faces: [], now: 4, padFace: pad) == .paused(.noFace))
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

    @Test func orbLocalityAnchorsCameraDuringDragAndHandsOverWhenOrbCrosses() {
        var f = DualCameraFusion()
        var t = 0.0
        // 起手在 Mac：光點在 Mac，即使 iPad 原始信心略高也不會搶走主控。
        for _ in 0..<25 {
            t += 1.0 / 30
            let out = f.update(mac: reading(0.75, at: CGPoint(x: 0.5, y: 0.5), time: t),
                               pad: reading(0.95, at: CGPoint(x: 0.5, y: 0.5), time: t),
                               now: t, dragging: true, orbSource: .mac)
            #expect(out.source == .mac)
        }
        // 光點／視窗移進 iPad 螢幕，且主手較居中於 iPad：權重翻轉並接手。
        for _ in 0..<30 {
            t += 1.0 / 30
            _ = f.update(mac: reading(0.75, at: CGPoint(x: 0.85, y: 0.5), time: t),
                         pad: reading(0.85, at: CGPoint(x: 0.5, y: 0.5), time: t),
                         now: t, dragging: true, orbSource: .pad)
        }
        #expect(f.activeSource == .pad)
    }

    @Test func deferSwitchPausesNormalSwitchDuringSwipeButAllowsLossTakeover() {
        var f = DualCameraFusion()
        var t = 0.0
        _ = f.update(mac: reading(0.5, time: t), pad: nil, now: t)
        for _ in 0..<25 {
            t += 1.0 / 30
            _ = f.update(mac: reading(0.5, time: t), pad: reading(0.95, time: t), now: t, deferSwitch: true)
        }
        #expect(f.activeSource == .mac)
        // 原鏡頭失去追蹤（超過 staleTimeout）時，即使 deferSwitch 為 true 仍應讓另一端立刻接管。
        let lostAt = t
        while t - lostAt < 0.35 {
            t += 1.0 / 30
            _ = f.update(mac: reading(0.5, time: lostAt), pad: reading(0.95, time: t), now: t, deferSwitch: true)
        }
        #expect(f.activeSource == .pad)
    }
}
