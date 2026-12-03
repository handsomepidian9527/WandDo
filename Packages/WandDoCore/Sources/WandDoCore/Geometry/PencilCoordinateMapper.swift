import AVFoundation
import CoreGraphics
import Foundation

/// Pencil 在 iPad 畫布上的座標 → Mac 的 Quartz 全域座標。
///
/// 串流影像以 `.resizeAspect` 顯示，上下或左右會有黑邊。直接拿視圖座標除以視圖大小會產生偏移，
/// 所以先用 `AVMakeRect` 算出影像實際佔用的矩形，再在那個矩形內正規化。
public enum PencilCoordinateMapper {

    public struct Mapped: Sendable, Equatable {
        /// 影像矩形內的正規化座標，已夾在 [0, 1]。
        public var normalized: CGPoint
        /// Mac 的 Quartz 全域座標（點）。
        public var quartz: CGPoint
        /// 原始位置是否落在影像矩形內（false 表示在黑邊上）。
        public var isInsideVideo: Bool
    }

    /// `.resizeAspect` 實際顯示的影像矩形。
    public static func videoRect(videoSize: CGSize, in bounds: CGRect) -> CGRect {
        guard videoSize.width > 0, videoSize.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        return AVMakeRect(aspectRatio: videoSize, insideRect: bounds)
    }

    /// - Parameters:
    ///   - viewPoint: 視圖座標。
    ///   - videoRect: `videoRect(videoSize:in:)` 的結果。
    ///   - displayBounds: 串流顯示器的 Quartz 邊界。
    /// - Returns: 影像矩形為空時回傳 nil。
    public static func map(viewPoint: CGPoint, videoRect: CGRect, displayBounds: CGRect) -> Mapped? {
        guard videoRect.width > 0, videoRect.height > 0, displayBounds.width > 0, displayBounds.height > 0 else { return nil }
        let rawX = (viewPoint.x - videoRect.minX) / videoRect.width
        let rawY = (viewPoint.y - videoRect.minY) / videoRect.height
        let inside = (0...1).contains(rawX) && (0...1).contains(rawY)
        let n = CGPoint(x: min(max(rawX, 0), 1), y: min(max(rawY, 0), 1))
        let q = CGPoint(x: displayBounds.minX + n.x * displayBounds.width, y: displayBounds.minY + n.y * displayBounds.height)
        return Mapped(normalized: n, quartz: q, isInsideVideo: inside)
    }
}
