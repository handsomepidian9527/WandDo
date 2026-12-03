import CoreGraphics
import Foundation

public enum StreamGeometry {
    /// 串流輸出的像素尺寸。
    ///
    /// 以「點尺寸 × 縮放倍率」得到實體像素，長邊超過 `maxLongEdge` 時等比例縮小（避免 4K 以上浪費頻寬與解碼力），
    /// 最後寬高都對齊為偶數（H.264 4:2:0 的要求）。
    public static func outputSize(pointSize: CGSize, backingScale: Double, maxLongEdge: Int = 2880) -> (width: Int, height: Int) {
        guard pointSize.width > 0, pointSize.height > 0, backingScale > 0 else { return (2, 2) }
        var w = Double(pointSize.width) * backingScale
        var h = Double(pointSize.height) * backingScale
        let longEdge = max(w, h)
        if longEdge > Double(maxLongEdge) {
            let ratio = Double(maxLongEdge) / longEdge
            w *= ratio
            h *= ratio
        }
        func even(_ v: Double) -> Int { max(2, (Int(v.rounded(.down)) / 2) * 2) }
        return (even(w), even(h))
    }
}
