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
            if let p = all[name] {
                joints[joint] = HandJointPoint(point: p.location, confidence: p.confidence)
            }
        }
        guard !joints.isEmpty else { return nil }
        return HandPose(chirality: chirality(of: observation), joints: joints)
    }

    public static func chirality(of observation: VNHumanHandPoseObservation) -> Chirality? {
        switch observation.chirality {
        case .left: .left
        case .right: .right
        default: nil
        }
    }
}
