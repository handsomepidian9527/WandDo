import CoreGraphics
import Foundation

public enum CameraSource: String, Codable, Sendable, Equatable {
    case mac
    case pad
}

/// Mac 鏡頭與 iPad 鏡頭的融合：任何時候只有一端負責驅動光球。看到較多手的鏡頭優先，只有一端看得到手就由它接手，
/// 兩端條件相當時才看臉的面向，再不然比較手部品質，
/// 並用防抖門檻避免兩端來回跳動，切換時用短暫的位置混合讓光球平滑接管。
public struct DualCameraFusion: Sendable {
    public struct Configuration: Sendable, Equatable {
        /// 另一端的信心度要比目前這端高出多少，才有資格接管。
        public var switchMargin: Float = 0.15
        /// 另一端必須「持續」領先這麼久才切換。
        public var dwell: TimeInterval = 0.3
        /// 切換之後至少維持這麼久才允許再次切換。
        public var minimumHold: TimeInterval = 0.6
        /// 超過這麼久沒有新資料，視為這一端看不到手（被遮蔽或離開畫面）。
        public var staleTimeout: TimeInterval = 0.25
        /// 切換時位置從舊光球位置混合到新位置的時間。
        public var blendDuration: TimeInterval = 0.25
        /// 雙手模式：先比「看到幾隻可用的手」，再比信心度。
        /// 目前這端已經有穩定的兩隻手時，另一端不會只因為主手信心略高就接管（那端可能只看到一隻）。
        /// 兩隻手永遠取自同一個鏡頭，不混用兩個未校正鏡頭的座標。
        public var preferTwoHands = false

        public init() {}
    }

    public struct Reading: Sendable, Equatable {
        public var selection: HandSelection
        public var time: TimeInterval
        public var face: FaceSummary?
        public var aspectRatio: Double?

        public init(selection: HandSelection, time: TimeInterval, face: FaceSummary? = nil, aspectRatio: Double? = nil) {
            self.face = face
            self.aspectRatio = aspectRatio
            self.selection = selection
            self.time = time
        }
    }

    public struct Output: Sendable, Equatable {
        public var selection: HandSelection
        /// 目前負責驅動光球的鏡頭。nil 代表兩端都沒看到手。
        public var source: CameraSource?
    }

    public var configuration: Configuration
    public private(set) var activeSource: CameraSource?

    /// 只接受有共同垂直區段的左右鄰屏。映射區與光球共用同一組 reach。
    public struct HorizontalPair: Sendable, Equatable {
        let mac: CGRect
        let pad: CGRect
        let region: CGRect
        let minimum: Float

        public init?(mac: CGRect, pad: CGRect, region: CGRect, minimum: Float) {
            guard !mac.isEmpty, !pad.isEmpty, !region.isEmpty,
                  mac.maxX == pad.minX || pad.maxX == mac.minX,
                  max(mac.minY, pad.minY) < min(mac.maxY, pad.maxY) else { return nil }
            self.mac = mac
            self.pad = pad
            self.region = region
            self.minimum = minimum
        }

        func progress(_ source: CameraSource, palm: CGPoint) -> CGFloat {
            let x = (palm.x - region.minX) / region.width
            return (source == .mac) == (mac.minX < pad.minX) ? x : 1 - x
        }
    }

    private var pair: HorizontalPair?
    private var edgeSince: TimeInterval?
    private var edgeArmed = true
    private var edgeOwner: CameraSource?

    private mutating func clearEdge() {
        edgeSince = nil
        edgeArmed = true
        edgeOwner = nil
    }

    private mutating func atEdge(_ source: CameraSource, current: Reading, next: Reading, now: TimeInterval, dragging: Bool) -> Bool {
        guard let pair, let hand = current.selection.primary, let candidate = next.selection.primary,
              hand.confidence >= pair.minimum, candidate.confidence >= pair.minimum,
              current.selection.count == 1, next.selection.count == 1 else {
            edgeSince = nil
            return false
        }
        let progress = pair.progress(source, palm: hand.palmCenter)
        // 移回內側，或拖曳中在同螢幕停留超過 0.6 秒後，自動重新解鎖反向接力（避免從 iPad 左側拖回 Mac 時卡死）。
        if progress < 0.80 || (dragging && now - lastSwitch >= 0.60) { edgeArmed = true }
        let threshold = dragging ? 0.90 : 0.94
        let dwell = dragging ? 0.06 : 0.10
        guard edgeArmed, progress >= threshold else { edgeSince = nil; return false }
        // 副鏡頭回報或計時器不能把同一張邊緣影格累計成持續推動。
        if edgeSince == nil { edgeSince = current.time }
        return current.time - (edgeSince ?? current.time) >= dwell
    }

    private var challengerSince: TimeInterval?
    private var lastSwitch: TimeInterval = -.infinity
    private var lastOutput: HandObservation?
    private var lastSeen: TimeInterval = -.infinity
    private var blendStart: TimeInterval?
    private var blendOffset: (point: CGSize, pinch: CGSize, palm: CGSize)?

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// Vision 的 yaw 有量化誤差。相近的角度只在臉大小差異明顯時才分勝負。
    static func facing(mac: FaceSummary?, pad: FaceSummary?) -> CameraSource? {
        guard let mac, let pad, mac.count <= 1, pad.count <= 1 else { return nil }
        if mac.singleFace && pad.count == 0 { return .mac }
        if pad.singleFace && mac.count == 0 { return .pad }
        guard mac.singleFace, pad.singleFace else { return nil }
        if let m = mac.yawDegrees, let p = pad.yawDegrees {
            if abs(m) - abs(p) >= 12 { return .pad }
            if abs(p) - abs(m) >= 12 { return .mac }
            if abs(abs(m) - abs(p)) > 6 { return nil }
        } else if mac.frontal != pad.frontal {
            return mac.frontal ? .mac : .pad
        }
        if pad.area > mac.area * 1.6 { return .pad }
        if mac.area > pad.area * 1.6 { return .mac }
        return nil
    }

    public mutating func update(mac: Reading?, pad: Reading?, now: TimeInterval,
                                horizontalPair: HorizontalPair? = nil, dragging: Bool = false,
                                orbSource: CameraSource? = nil, deferSwitch: Bool = false) -> Output {
        if pair != horizontalPair {
            pair = horizontalPair
            clearEdge()
            blendStart = nil
            blendOffset = nil
        }
        func score(_ r: Reading?) -> Float? {
            guard let r, now - r.time <= configuration.staleTimeout else { return nil }
            if let p = r.selection.primary { return p.confidence }
            // 雙手模式下，主手暫時被遮住、副手還在：這端仍算「看得到手」，不要立刻被另一端搶走。
            if configuration.preferTwoHands, r.selection.secondary != nil { return 0 }
            return nil
        }
        func completeness(_ r: Reading?) -> Int {
            guard configuration.preferTwoHands, let r else { return 1 }
            return r.selection.count
        }
        func freshFace(_ reading: Reading?) -> FaceSummary? {
            guard let reading, now - reading.time <= configuration.staleTimeout else { return nil }
            return reading.face
        }
        let facing = Self.facing(mac: freshFace(mac), pad: freshFace(pad))
        let macScore = score(mac), padScore = score(pad)

        func reading(_ s: CameraSource) -> Reading? { s == .mac ? mac : pad }
        func scoreOf(_ s: CameraSource) -> Float? { s == .mac ? macScore : padScore }
        func weight(for source: CameraSource, reading r: Reading?, baseScore: Float) -> Float {
            var w = baseScore
            if let palm = r?.selection.primary?.palmCenter {
                let dist = Float(hypot(Double(palm.x - 0.5), Double(palm.y - 0.5)))
                w += max(0, 0.25 - dist * 0.5)
            }
            if orbSource == source {
                w += dragging ? 0.40 : 0.15
            }
            if !dragging, facing == source {
                w += 0.70
            }
            return w
        }

        // 兩端都沒有手。
        if macScore == nil && padScore == nil {
            // 放下手後可能已經轉向另一塊螢幕，再次舉手時重新選擇。
            edgeSince = nil
            if now - lastSeen > TwoHandResize.occlusionGrace { activeSource = nil; clearEdge() }
            challengerSince = nil
            lastOutput = nil
            blendStart = nil
            blendOffset = nil
            return Output(selection: .none, source: nil)
        }

        lastSeen = now
        // 規則：1) 看到的手比較多的鏡頭優先（雙手模式）；2) 只有一端看得到手，就由那一端接手
        // （抓著視窗跨過 Mac ↔ iPad 的邊界時不會中斷）；3) 兩端條件相當，依主手居中度、光點所在螢幕與面向權重決定。
        if let current = activeSource, let currentScore = scoreOf(current) {
            let other: CameraSource = current == .mac ? .pad : .mac
            if deferSwitch {
                edgeSince = nil
                challengerSince = nil
            } else if let otherScore = scoreOf(other), let here = reading(current), let there = reading(other) {
                let currentHands = completeness(here), otherHands = completeness(there)
                let cross = atEdge(current, current: here, next: there, now: now, dragging: dragging)
                // 接力後仍朝向原螢幕時，臉部或信心差不能把光球拉回去。
                if facing == current { edgeOwner = nil }
                let allowWeighted = edgeOwner == nil && (orbSource != nil || pair == nil || !dragging)
                let otherWins: Bool
                if otherHands != currentHands {
                    otherWins = otherHands > currentHands
                } else if allowWeighted {
                    let currentWeight = weight(for: current, reading: here, baseScore: currentScore)
                    let otherWeight = weight(for: other, reading: there, baseScore: otherScore)
                    otherWins = otherWeight > currentWeight + configuration.switchMargin
                } else {
                    otherWins = false
                }
                if cross && now - lastSwitch >= 0.20 {
                    switchTo(other, now: now, newReading: there)
                    edgeOwner = other
                } else if otherWins {
                    if challengerSince == nil { challengerSince = now }
                    if let since = challengerSince, now - since >= configuration.dwell, now - lastSwitch >= configuration.minimumHold {
                        switchTo(other, now: now, newReading: there)
                    }
                } else {
                    challengerSince = nil
                }
            } else {
                edgeSince = nil
                challengerSince = nil
            }
        } else {
            // 目前這端看不到手（被遮蔽、離開畫面，或還沒選過）：另一端有手就立刻接管。
            let target: CameraSource
            switch (macScore, padScore) {
            case (nil, _): target = .pad
            case (_, nil): target = .mac
            case let (m?, p?):
                if completeness(mac) != completeness(pad) { target = completeness(mac) > completeness(pad) ? .mac : .pad }
                else {
                    let mw = weight(for: .mac, reading: mac, baseScore: m)
                    let pw = weight(for: .pad, reading: pad, baseScore: p)
                    target = mw >= pw ? .mac : .pad
                }
            }
            switchTo(target, now: now, newReading: reading(target))
        }

        guard let source = activeSource, var selection = reading(source)?.selection else {
            return Output(selection: .none, source: activeSource)
        }
        guard var primary = selection.primary else {
            return Output(selection: configuration.preferTwoHands ? selection : .none, source: source)
        }

        // 切換後短暫混合，避免光球瞬間跳位。
        if !configuration.preferTwoHands, let start = blendStart, let offset = blendOffset {
            let t = min(max((now - start) / configuration.blendDuration, 0), 1)
            if t >= 1 {
                blendStart = nil
                blendOffset = nil
            } else {
                let k = CGFloat(1 - t)
                primary.pointTip.x += offset.point.width * k; primary.pointTip.y += offset.point.height * k
                primary.pinchPoint.x += offset.pinch.width * k; primary.pinchPoint.y += offset.pinch.height * k
                primary.palmCenter.x += offset.palm.width * k; primary.palmCenter.y += offset.palm.height * k
            }
        }
        selection.primary = primary
        lastOutput = primary
        return Output(selection: selection, source: source)
    }

    private mutating func switchTo(_ source: CameraSource, now: TimeInterval, newReading: Reading?) {
        guard source != activeSource else { return }
        clearEdge()
        if activeSource != nil, let pair, let hand = newReading?.selection.primary {
            edgeArmed = pair.progress(source, palm: hand.palmCenter) < 0.80
        }
        // 雙手距離必須來自同一幀。只混合主手會讓切鏡頭本身變成縮放動作。
        if pair == nil, !configuration.preferTwoHands, configuration.blendDuration > 0,
           let previous = lastOutput, let new = newReading?.selection.primary {
            blendOffset = (
                CGSize(width: previous.pointTip.x - new.pointTip.x, height: previous.pointTip.y - new.pointTip.y),
                CGSize(width: previous.pinchPoint.x - new.pinchPoint.x, height: previous.pinchPoint.y - new.pinchPoint.y),
                CGSize(width: previous.palmCenter.x - new.palmCenter.x, height: previous.palmCenter.y - new.palmCenter.y)
            )
            blendStart = now
        } else {
            blendOffset = nil
            blendStart = nil
        }
        activeSource = source
        lastSwitch = now
        challengerSince = nil
    }
}
