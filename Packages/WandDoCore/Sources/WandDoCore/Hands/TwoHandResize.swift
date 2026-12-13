import CoreGraphics
import Foundation

/// 雙手捏合後向外拉開／向內靠攏，縮放視窗（鋼鐵人式）。
///
/// 縮放倍率 = 兩手目前的距離 ÷ 開始時的距離。視窗以中心為準縮放，並限制在最小尺寸與螢幕可用範圍內。
public struct TwoHandResize: Sendable, Equatable {
    public static let occlusionGrace: TimeInterval = 0.33

    /// 先用三幀中位數排除單幀尖峰，再以實際時間平滑。停止時忽略約 2 個 VGA 像素的擺動。
    struct DistanceFilter: Sendable {
        private var recent: [Double] = []
        private var target = 0.0
        private var value = 0.0
        private var time = 0.0

        mutating func reset(to distance: Double, now: TimeInterval) {
            recent = [distance, distance]
            target = distance
            value = distance
            time = now
        }

        mutating func feed(_ distance: Double, now: TimeInterval) -> Double {
            if recent.isEmpty { reset(to: distance, now: now) }
            recent.append(distance)
            let median = recent.sorted()[1]
            recent.removeFirst()
            if abs(median - target) >= 0.004 { target = median }
            let alpha = 1 - exp(-max(0, now - time) / 0.045)
            value += alpha * (target - value)
            time = now
            return value
        }
    }

    public static let minimumScale = 0.25
    public static let maximumScale = 4.0
    /// 開始時兩手至少要隔這麼遠（使用者視角空間），太近的話倍率會劇烈跳動。
    public static let minimumStartDistance = 0.05

    public let startDistance: Double
    public let aspectRatio: Double
    public let baseFrame: CGRect
    public let minimumSize: CGSize
    public let maximumSize: CGSize

    /// - Parameters:
    ///   - aspectRatio: 鏡頭影像寬高比，用來補正 x 與 y 的尺度差。
    ///   - baseFrame: 開始縮放時的視窗 frame。
    ///   - maximumSize: 通常是目標螢幕可用範圍的大小。
    /// - Returns: 兩手開始時太近就回傳 nil。
    public init?(
        startA: CGPoint, startB: CGPoint, aspectRatio: Double = 1,
        baseFrame: CGRect, minimumSize: CGSize = CGSize(width: 240, height: 160), maximumSize: CGSize
    ) {
        let d = Self.distance(startA, startB, aspectRatio: aspectRatio)
        guard d >= Self.minimumStartDistance, baseFrame.width > 0, baseFrame.height > 0 else { return nil }
        startDistance = d
        self.aspectRatio = aspectRatio
        self.baseFrame = baseFrame
        self.minimumSize = minimumSize
        self.maximumSize = maximumSize
    }

    /// 目前兩手距離對應的縮放倍率（已夾在 `minimumScale...maximumScale`）。
    public func scale(a: CGPoint, b: CGPoint) -> Double {
        Self.scale(startDistance: startDistance, a: a, b: b, aspectRatio: aspectRatio)
    }

    public static func scale(startDistance: Double, a: CGPoint, b: CGPoint, aspectRatio: Double) -> Double {
        guard startDistance > 0 else { return 1 }
        let raw = distance(a, b, aspectRatio: aspectRatio) / startDistance
        return min(max(raw, minimumScale), maximumScale)
    }

    /// 套用倍率後的視窗 frame：保持中心不動，尺寸限制在 `minimumSize...maximumSize`。
    public func frame(scale: Double) -> CGRect {
        Self.frame(base: baseFrame, scale: scale, minimumSize: minimumSize, maximumSize: maximumSize)
    }

    /// 只需要倍率就能算出視窗 frame（Mac 的視窗引擎只收到倍率）。
    public static func frame(base: CGRect, scale: Double, minimumSize: CGSize = CGSize(width: 240, height: 160), maximumSize: CGSize) -> CGRect {
        let s = min(max(scale, minimumScale), maximumScale)
        let width = min(max(base.width * s, minimumSize.width), max(maximumSize.width, minimumSize.width))
        let height = min(max(base.height * s, minimumSize.height), max(maximumSize.height, minimumSize.height))
        return CGRect(x: base.midX - width / 2, y: base.midY - height / 2, width: width, height: height)
    }

    public static func distance(_ a: CGPoint, _ b: CGPoint, aspectRatio: Double) -> Double {
        hypot(Double(a.x - b.x) * aspectRatio, Double(a.y - b.y))
    }
}
