import CoreGraphics
import Foundation

/// 前置鏡頭看到的手 → Mac 螢幕座標。
public enum CameraPointMapper {
    /// 兩個未校正的鏡頭只能在全域座標接力。拖曳保留偏移，瞄準則逐步回到絕對位置。
    public struct Handoff: Sendable {
        private let offset: CGPoint
        private let start: TimeInterval

        public init(pointer: CGPoint, mapped: CGPoint, now: TimeInterval) {
            offset = CGPoint(x: pointer.x - mapped.x, y: pointer.y - mapped.y)
            start = now
        }

        public func position(_ mapped: CGPoint, dragging: Bool, now: TimeInterval) -> CGPoint {
            let weight = dragging ? 1 : max(0, 1 - (now - start) / 0.20)
            return CGPoint(x: mapped.x + offset.x * weight, y: mapped.y + offset.y * weight)
        }
    }

    /// iPad 對應實際串流的顯示器。Mac 單獨使用時保留原有的「所有螢幕」選項。
    public static func trackingBounds(source: CameraSource?, displays: [DisplayInfo], streamedID: DisplayID?,
                                      macPreference: DisplayID?, padActive: Bool) -> CGRect {
        let stream = displays.first { $0.id == streamedID }
        if source == .pad, let stream { return stream.bounds }
        if let preferred = displays.first(where: { $0.id == macPreference }) { return preferred.bounds }
        if padActive, let stream {
            let local = displays.filter { $0.id != stream.id }
            return (local.first(where: \.isPrimary) ?? local.first ?? stream).bounds
        }
        return QuartzGeometry.unionBounds(of: displays) ?? .zero
    }

    /// 預設的有效區域（鏡射、由上而下的正規化座標）。
    /// 手很少會舉到畫面邊緣，所以只取中間一塊對應到整個螢幕，才碰得到螢幕四個角落。
    public static let defaultActiveRegion = CGRect(x: 0.15, y: 0.2, width: 0.7, height: 0.6)

    /// - Parameters:
    ///   - visionPoint: Vision 座標（原點在左下，0...1，影像未鏡射）。
    ///   - activeRegion: 鏡射後、由上而下座標系中的有效區域。
    ///   - mirrored: 前置鏡頭必須鏡射：使用者的手往右移，影像裡的手往左移，要翻回來。
    /// - Returns: 螢幕正規化座標（原點在左上，0...1，已夾緊）。
    public static func screenPoint(visionPoint: CGPoint, activeRegion: CGRect = defaultActiveRegion, mirrored: Bool = true) -> CGPoint {
        let x = mirrored ? 1 - visionPoint.x : visionPoint.x
        let y = 1 - visionPoint.y   // Vision 原點在左下，螢幕原點在左上
        guard activeRegion.width > 0, activeRegion.height > 0 else { return CGPoint(x: clamp(x), y: clamp(y)) }
        return CGPoint(
            x: clamp((x - activeRegion.minX) / activeRegion.width),
            y: clamp((y - activeRegion.minY) / activeRegion.height)
        )
    }

    /// Vision 座標（原點左下、影像未鏡射）→ 使用者視角空間（原點左上、x 向使用者右手邊增加）。
    public static func userView(visionPoint: CGPoint, mirrored: Bool = true) -> CGPoint {
        CGPoint(x: mirrored ? 1 - visionPoint.x : visionPoint.x, y: 1 - visionPoint.y)
    }

    /// 使用者視角空間 → 螢幕正規化座標：把 `region` 拉伸到整個螢幕，並夾緊在 0...1。
    public static func screenPoint(userView point: CGPoint, region: CGRect, allowHorizontalOverflow: Bool = false) -> CGPoint {
        guard region.width > 0, region.height > 0 else { return CGPoint(x: clamp(point.x), y: clamp(point.y)) }
        let x = (point.x - region.minX) / region.width
        return CGPoint(
            x: allowHorizontalOverflow ? x : clamp(x),
            y: clamp((point.y - region.minY) / region.height)
        )
    }

    /// 正規化螢幕座標 → Quartz 全域座標。
    public static func quartzPoint(normalized: CGPoint, in bounds: CGRect) -> CGPoint {
        CGPoint(x: bounds.minX + normalized.x * bounds.width, y: bounds.minY + normalized.y * bounds.height)
    }

    private static func clamp(_ v: CGFloat) -> CGFloat { min(max(v, 0), 1) }
}

/// 從手部關鍵點決定「魔杖位置」。
///
/// 握筆時食指與拇指捏著筆身，兩個指尖的中點最接近握筆中心，也最穩定；
/// 只有其中一個可信時退回單一指尖。
public enum WandPointSelector {
    public struct Joint: Sendable, Equatable {
        public var point: CGPoint
        public var confidence: Float
        public init(point: CGPoint, confidence: Float) {
            self.point = point
            self.confidence = confidence
        }
    }

    public static func select(indexTip: Joint?, thumbTip: Joint?, minConfidence: Float = 0.3) -> CGPoint? {
        let index = indexTip.flatMap { $0.confidence >= minConfidence ? $0.point : nil }
        let thumb = thumbTip.flatMap { $0.confidence >= minConfidence ? $0.point : nil }
        switch (index, thumb) {
        case let (i?, t?): return CGPoint(x: (i.x + t.x) / 2, y: (i.y + t.y) / 2)
        case let (i?, nil): return i
        case let (nil, t?): return t
        default: return nil
        }
    }
}
