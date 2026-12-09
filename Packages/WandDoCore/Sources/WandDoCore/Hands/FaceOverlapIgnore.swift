import CoreGraphics

/// 臉框為 Vision 座標；手部座標為鏡射後、原點在左上的使用者視角。
public struct FaceOverlapIgnore: Sendable {
    public var sideExpansion = 0.10
    public var chinExpansion = 0.20

    public init() {}

    public func protectionRect(visionFace: CGRect) -> CGRect {
        let x = 1 - visionFace.maxX
        let y = 1 - visionFace.maxY
        return CGRect(x: x - visionFace.width * sideExpansion, y: y,
                      width: visionFace.width * (1 + 2 * sideExpansion),
                      height: visionFace.height * (1 + chinExpansion))
    }

    public func ignores(_ hand: HandObservation, faces: [CGRect]) -> Bool {
        faces.contains { face in
            let rect = protectionRect(visionFace: face)
            return rect.contains(hand.palmCenter) || hand.wrist.map { rect.contains($0) } == true
        }
    }
}
