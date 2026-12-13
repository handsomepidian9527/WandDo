import CoreGraphics
import Foundation

// 手勢辨識的共用資料模型。座標一律使用「使用者視角空間」（User View Space）：
// 原點在左上、x 向使用者的右手邊增加、y 向下增加、範圍 0...1。
// 前置鏡頭的原始影像是左右相反的（Vision 的原點又在左下），所以在最前面就轉成這個空間，
// 之後 Mac 鏡頭、iPad 鏡頭、忽略區、手勢判定全部使用同一個座標系。

/// 左右手。Vision 在判斷不出來時會回報 unknown，這裡以 `nil` 表示。
public enum Chirality: String, Codable, Sendable, Equatable {
    case left
    case right

    public var opposite: Chirality { self == .left ? .right : .left }
}

public enum HandJoint: String, CaseIterable, Sendable {
    case wrist
    case thumbCMC, thumbMP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip
    case middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip
    case littleMCP, littlePIP, littleDIP, littleTip
}

public struct HandJointPoint: Sendable, Equatable {
    public var point: CGPoint
    public var confidence: Float

    public init(point: CGPoint, confidence: Float) {
        self.point = point
        self.confidence = confidence
    }
}

/// 一隻手的 21 個關節（任意座標系，只要同一隻手內一致；分類只用相對距離）。
public struct HandPose: Sendable, Equatable {
    public var chirality: Chirality?
    public var joints: [HandJoint: HandJointPoint]

    public init(chirality: Chirality?, joints: [HandJoint: HandJointPoint]) {
        self.chirality = chirality
        self.joints = joints
    }

    public func point(_ joint: HandJoint, minConfidence: Float) -> CGPoint? {
        guard let j = joints[joint], j.confidence >= minConfidence else { return nil }
        return j.point
    }

    /// 所有可用關節的平均信心度。
    public var meanConfidence: Float {
        guard !joints.isEmpty else { return 0 }
        return joints.values.map(\.confidence).reduce(0, +) / Float(joints.count)
    }
}

/// 手的姿勢。
public enum HandPosture: String, Codable, Sendable, CaseIterable, Equatable {
    /// 資料不足，無法判斷。
    case unknown
    /// 劍指：食指與中指伸直併攏，其餘手指收起。用來瞄準。
    case point
    /// 拇指與食指捏合。用來鎖定／解鎖。
    case pinch
    /// 五指張開。
    case openPalm
    /// 握拳。
    case fist
    /// 食指、中指、無名指伸直併攏，小指收起。用來切換桌面。
    case threeFingers
    /// 其他姿勢（放鬆、打字、托下巴…）。不會觸發任何動作。
    case other
}

/// 分類完成的一隻手。這是 Mac 鏡頭與 iPad 鏡頭共用的格式，也是 `remoteHandObservation` 的內容，
/// 只有座標與姿勢，不含任何影像。
public struct HandObservation: Codable, Sendable, Equatable {
    public var chirality: Chirality?
    public var posture: HandPosture
    /// 食指指尖（劍指的瞄準點）。
    public var pointTip: CGPoint
    /// 拇指與食指指尖的中點（捏合點，也是握筆處）。
    public var pinchPoint: CGPoint
    /// 手掌中心（手腕與中指根部的中點）。用於忽略區判定與揮動偵測。
    public var palmCenter: CGPoint
    /// 0...1。所有關節的平均信心度。
    public var wrist: CGPoint?
    public var confidence: Float
    /// 0...1。捏合與手掌需要的關鍵點（拇指尖、食指尖、手腕、中指根部）中**最低**的信心度。
    /// 平均信心度可能很高，卻剛好看不清楚拇指或食指；雙手縮放靠的就是這幾個點。
    /// 舊版 iPad 不會送這個欄位，此時為 nil。
    public var keyJointConfidence: Float?

    public init(
        chirality: Chirality?, posture: HandPosture, pointTip: CGPoint, pinchPoint: CGPoint, palmCenter: CGPoint,
        confidence: Float, keyJointConfidence: Float? = nil, wrist: CGPoint? = nil
    ) {
        self.chirality = chirality
        self.posture = posture
        self.pointTip = pointTip
        self.pinchPoint = pinchPoint
        self.palmCenter = palmCenter
        self.wrist = wrist
        self.confidence = confidence
        self.keyJointConfidence = keyJointConfidence
    }

    /// 這隻手用來捏合與縮放的關鍵點是否夠清楚。
    public func keyJointsClear(minimum: Float) -> Bool {
        (keyJointConfidence ?? confidence) >= minimum
    }
}

/// 只描述臉的數量、最大臉佔畫面的面積與左右轉角。nil 摘要代表未知，count == 0 才是確定沒看到臉。
public struct FaceSummary: Codable, Sendable, Equatable {
    public var count: Int
    public var area: Double
    public var yawDegrees: Double?

    public init(count: Int, area: Double, yawDegrees: Double? = nil) {
        self.count = count
        self.area = area
        self.yawDegrees = yawDegrees
    }

    var singleFace: Bool { count == 1 && area > 0 && area <= 1 }
    var frontal: Bool { singleFace && abs(yawDegrees ?? 180) <= 30 }
}

/// 某個鏡頭某一幀看到的所有手。
public struct HandFrame: Codable, Sendable, Equatable {
    public var hands: [HandObservation]

    public var face: FaceSummary?
    /// 轉正後的影像寬高比，舊版沒有這兩個欄位。
    public var aspectRatio: Double?

    public init(hands: [HandObservation], face: FaceSummary? = nil, aspectRatio: Double? = nil) {
        self.hands = hands
        self.face = face
        self.aspectRatio = aspectRatio
    }

    public static let empty = HandFrame(hands: [])
}

/// iPad 前鏡頭協作追蹤傳給 Mac 的內容。只有手部與面向摘要，不含影像。
public typealias RemoteHandObservation = HandFrame
