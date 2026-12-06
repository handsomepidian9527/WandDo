import Foundation

/// 註冊本人的三個角度。
public enum FaceEnrollmentStep: Int, Sendable, CaseIterable, Equatable {
    case front
    case mainScreen
    case sideScreen

    public var title: String {
        switch self {
        case .front: "① 正面看鏡頭"
        case .mainScreen: "② 看主螢幕"
        case .sideScreen: "③ 看側邊的大螢幕或 iPad"
        }
    }

    /// 這個角度可接受的頭部轉角範圍（度，取絕對值）。
    var yawRange: ClosedRange<Double> {
        switch self {
        case .front: 0...15
        case .mainScreen: 0...25
        case .sideScreen: 12...45
        }
    }
}

public enum FaceEnrollmentCheck: Sendable, Equatable {
    case ready
    case noFace
    case multipleFaces
    case wrongAngle(String)

    public var message: String? {
        switch self {
        case .ready: nil
        case .noFace: "沒有看到臉"
        case .multipleFaces: "畫面中有多張臉，請只留你自己"
        case .wrongAngle(let hint): hint
        }
    }
}

/// 「註冊我的臉」精靈的進度（純邏輯）。每一步擷取一筆特徵向量，三步完成。
public struct FaceEnrollment: Sendable, Equatable {
    public private(set) var captured: [FaceEnrollmentStep: Data] = [:]

    public init() {}

    public var currentStep: FaceEnrollmentStep? {
        FaceEnrollmentStep.allCases.first { captured[$0] == nil }
    }
    public var isComplete: Bool { currentStep == nil }
    /// 依步驟順序排列的樣本。
    public var samples: [Data] { FaceEnrollmentStep.allCases.compactMap { captured[$0] } }

    /// 目前的畫面能不能擷取這一步。
    public func check(faces: [FaceReading]) -> FaceEnrollmentCheck {
        guard let step = currentStep else { return .ready }
        if faces.isEmpty { return .noFace }
        if faces.count > 1 { return .multipleFaces }
        guard let yaw = faces[0].yawDegrees.map(abs) else { return .ready }   // 沒有轉角資料：不擋
        if yaw < step.yawRange.lowerBound { return .wrongAngle("再把頭轉向側邊一點") }
        if yaw > step.yawRange.upperBound { return .wrongAngle("頭轉太多了，轉回來一點") }
        return .ready
    }

    /// 記下目前這一步的特徵向量。
    @discardableResult
    public mutating func capture(_ featurePrint: Data) -> Bool {
        guard let step = currentStep, !featurePrint.isEmpty else { return false }
        captured[step] = featurePrint
        return true
    }

    public mutating func reset() {
        captured.removeAll()
    }
}
