import CoreGraphics
import Foundation

/// 在「Quartz 來源區域」與「視圖座標」之間做等比例（aspect-fit，置中）映射。
///
/// - iPad 全螢幕串流：`source` 傳串流顯示器的 `bounds`，`viewSize` 傳 `VideoDisplayView` 大小。
/// - 桌面 Minimap：`source` 傳 `QuartzGeometry.unionBounds(of:)`。
public struct ViewportMapper: Sendable, Equatable {
    public let source: CGRect
    public let viewSize: CGSize
    /// 來源內容在視圖中實際佔用的區域（含 letterbox 之外的部分不計）。
    public let fittedRect: CGRect
    /// 視圖點 / Quartz 點。
    public let scale: CGFloat

    /// 來源或視圖尺寸為 0 時回傳 nil。
    public init?(source: CGRect, viewSize: CGSize) {
        guard source.width > 0, source.height > 0, viewSize.width > 0, viewSize.height > 0 else {
            return nil
        }
        let scale = min(viewSize.width / source.width, viewSize.height / source.height)
        let fitted = CGSize(width: source.width * scale, height: source.height * scale)
        self.source = source
        self.viewSize = viewSize
        self.scale = scale
        self.fittedRect = CGRect(
            x: (viewSize.width - fitted.width) / 2,
            y: (viewSize.height - fitted.height) / 2,
            width: fitted.width,
            height: fitted.height
        )
    }

    /// 視圖座標 → Quartz 全域座標。
    /// - Parameter clamped: true 時，落在 letterbox 黑邊的點會夾到內容邊緣；false 時回傳 nil。
    public func toSource(_ viewPoint: CGPoint, clamped: Bool = true) -> CGPoint? {
        var p = viewPoint
        if !fittedRect.contains(p) {
            guard clamped else { return nil }
            p.x = min(max(p.x, fittedRect.minX), fittedRect.maxX)
            p.y = min(max(p.y, fittedRect.minY), fittedRect.maxY)
        }
        return CGPoint(
            x: source.minX + (p.x - fittedRect.minX) / scale,
            y: source.minY + (p.y - fittedRect.minY) / scale
        )
    }

    /// Quartz 全域座標 → 視圖座標。
    public func toView(_ sourcePoint: CGPoint) -> CGPoint {
        CGPoint(
            x: fittedRect.minX + (sourcePoint.x - source.minX) * scale,
            y: fittedRect.minY + (sourcePoint.y - source.minY) * scale
        )
    }

    public func toView(_ sourceRect: CGRect) -> CGRect {
        CGRect(
            x: fittedRect.minX + (sourceRect.minX - source.minX) * scale,
            y: fittedRect.minY + (sourceRect.minY - source.minY) * scale,
            width: sourceRect.width * scale,
            height: sourceRect.height * scale
        )
    }

    public func toSource(_ viewRect: CGRect) -> CGRect {
        CGRect(
            x: source.minX + (viewRect.minX - fittedRect.minX) / scale,
            y: source.minY + (viewRect.minY - fittedRect.minY) / scale,
            width: viewRect.width / scale,
            height: viewRect.height / scale
        )
    }
}
