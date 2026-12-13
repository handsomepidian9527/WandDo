import CoreGraphics
import Foundation
import Vision

/// 把 Vision 的手部姿態觀測轉成 `HandPose`。Mac 與 iPad 共用，兩端的分類結果因此一致。
public enum VisionHandAdapter {
    private static let mapping: [(HandJoint, VNHumanHandPoseObservation.JointName)] = [
        (.wrist, .wrist),
        (.thumbCMC, .thumbCMC), (.thumbMP, .thumbMP), (.thumbIP, .thumbIP), (.thumbTip, .thumbTip),
        (.indexMCP, .indexMCP), (.indexPIP, .indexPIP), (.indexDIP, .indexDIP), (.indexTip, .indexTip),
        (.middleMCP, .middleMCP), (.middlePIP, .middlePIP), (.middleDIP, .middleDIP), (.middleTip, .middleTip),
        (.ringMCP, .ringMCP), (.ringPIP, .ringPIP), (.ringDIP, .ringDIP), (.ringTip, .ringTip),
        (.littleMCP, .littleMCP), (.littlePIP, .littlePIP), (.littleDIP, .littleDIP), (.littleTip, .littleTip),
    ]

    /// - Returns: 關節座標為 Vision 的原始座標（原點左下、影像未鏡射）。
    public static func pose(from observation: VNHumanHandPoseObservation) -> HandPose? {
        guard let all = try? observation.recognizedPoints(.all) else { return nil }
        var joints: [HandJoint: HandJointPoint] = [:]
        for (joint, name) in mapping {
            if let p = all[name], p.location.x.isFinite, p.location.y.isFinite, p.confidence.isFinite {
                joints[joint] = HandJointPoint(point: p.location, confidence: p.confidence)
            }
        }
        guard !joints.isEmpty else { return nil }
        return HandPose(chirality: chirality(of: observation), joints: joints)
    }

    /// 兩端採用相同的近距離臉框與角度單位；不傳臉框、照片或辨識特徵。
    public static let minimumFaceWidth = 0.08

    public static func faceSummary(_ faces: [VNFaceObservation]) -> FaceSummary {
        let nearby = faces.filter { $0.boundingBox.width >= minimumFaceWidth }
        func area(_ face: VNFaceObservation) -> Double { face.boundingBox.width * face.boundingBox.height }
        let largest = nearby.max { area($0) < area($1) }
        return FaceSummary(count: nearby.count, area: largest.map(area) ?? 0,
                           yawDegrees: largest?.yaw.map { $0.doubleValue * 180 / .pi })
    }

    public static func chirality(of observation: VNHumanHandPoseObservation) -> Chirality? {
        switch observation.chirality {
        case .left: .left
        case .right: .right
        default: nil
        }
    }
}
