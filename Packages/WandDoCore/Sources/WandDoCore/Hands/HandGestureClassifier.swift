import CoreGraphics
import Foundation

/// 手部姿勢分類（純邏輯）。只用關節之間的相對距離，所以與手的大小、遠近無關。
///
/// 距離都以「掌長」（手腕到中指根部）正規化。手指伸直程度用「指尖到手腕的距離 ÷ 指根到手腕的距離」判斷：
/// 伸直時約 1.8–2.5，完全握起時約 0.7–1.1。
public struct HandGestureClassifier: Sendable {
    public struct Configuration: Sendable, Equatable {
        /// 手指伸直的比值下限。
        public var extendedRatio = 1.55
        /// 手指收起的比值上限。介於兩者之間視為「半彎」。
        public var curledRatio = 1.3
        /// 拇指張開：拇指尖到食指根部的距離 ÷ 掌長。
        public var thumbExtendedRatio = 0.7
        /// 兩根手指「併攏」：指尖距離 ÷ 掌長 的上限。
        public var togetherRatio = 0.45
        /// 捏合：拇指尖與食指尖距離 ÷ 掌長，進入與離開使用不同門檻（遲滯），避免在門檻附近抖動。
        public var pinchEnterRatio = 0.28
        public var pinchExitRatio = 0.42
        /// 低於這個信心度的關節視為不存在。
        public var minJointConfidence: Float = 0.3
        /// 影像寬高比（寬 ÷ 高）。Vision 的座標是依影像正規化的，x 與 y 的實際尺度不同，需要補正。
        public var aspectRatio = 1.0

        public init() {}
    }

    public var configuration: Configuration

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    private enum FingerState { case extended, curled, between, unknown }

    /// - Parameter previous: 上一幀的姿勢，用來對捏合做遲滯。
    public func classify(_ pose: HandPose, previous: HandPosture = .unknown) -> HandPosture {
        let c = configuration
        func p(_ j: HandJoint) -> CGPoint? { pose.point(j, minConfidence: c.minJointConfidence) }
        func dist(_ a: CGPoint, _ b: CGPoint) -> Double {
            hypot(Double(a.x - b.x) * c.aspectRatio, Double(a.y - b.y))
        }

        guard let wrist = p(.wrist), let middleMCP = p(.middleMCP) else { return .unknown }
        let palm = dist(wrist, middleMCP)
        guard palm > 1e-6 else { return .unknown }

        func finger(_ tip: HandJoint, _ mcp: HandJoint) -> FingerState {
            guard let t = p(tip), let m = p(mcp) else { return .unknown }
            let base = dist(m, wrist)
            guard base > 1e-6 else { return .unknown }
            let ratio = dist(t, wrist) / base
            if ratio >= c.extendedRatio { return .extended }
            if ratio <= c.curledRatio { return .curled }
            return .between
        }
        let index = finger(.indexTip, .indexMCP)
        let middle = finger(.middleTip, .middleMCP)
        let ring = finger(.ringTip, .ringMCP)
        let little = finger(.littleTip, .littleMCP)

        // 捏合優先：拇指尖與食指尖碰在一起（即使其他手指伸直，例如 OK 手勢）。
        if let thumbTip = p(.thumbTip), let indexTip = p(.indexTip) {
            let threshold = previous == .pinch ? c.pinchExitRatio : c.pinchEnterRatio
            if dist(thumbTip, indexTip) / palm < threshold { return .pinch }
        }

        func notExtended(_ s: FingerState) -> Bool { s == .curled || s == .between }
        func together(_ a: HandJoint, _ b: HandJoint) -> Bool {
            guard let pa = p(a), let pb = p(b) else { return false }
            return dist(pa, pb) / palm < c.togetherRatio
        }

        // 拇指張開？（五指張開需要）
        var thumbOut = false
        if let thumbTip = p(.thumbTip), let indexMCP = p(.indexMCP) {
            thumbOut = dist(thumbTip, indexMCP) / palm >= c.thumbExtendedRatio
        }

        if index == .extended, middle == .extended, ring == .extended, little == .extended, thumbOut { return .openPalm }
        if index == .curled, middle == .curled, ring == .curled, little == .curled { return .fist }
        if index == .extended, middle == .extended, ring == .extended, notExtended(little),
           together(.indexTip, .middleTip), together(.middleTip, .ringTip) { return .threeFingers }
        if index == .extended, middle == .extended, notExtended(ring), notExtended(little),
           together(.indexTip, .middleTip) { return .point }
        return .other
    }
}

/// 把 `HandPose` 分類並轉成 `HandObservation`（使用者視角空間）。
public struct HandAnalyzer: Sendable {
    public var classifier: HandGestureClassifier
    /// 前置鏡頭的影像是未鏡射的，預設需要左右翻轉成使用者視角。
    public var mirrored = true

    public init(classifier: HandGestureClassifier = HandGestureClassifier(), mirrored: Bool = true) {
        self.classifier = classifier
        self.mirrored = mirrored
    }

    /// Vision 座標（原點左下、影像未鏡射）→ 使用者視角空間（原點左上、已鏡射）。
    public func userView(_ visionPoint: CGPoint) -> CGPoint {
        CameraPointMapper.userView(visionPoint: visionPoint, mirrored: mirrored)
    }

    /// - Returns: 缺少手腕或中指根部（無法建立手掌）時回傳 nil。
    public func analyze(_ pose: HandPose, previous: HandPosture = .unknown) -> HandObservation? {
        let minConfidence = classifier.configuration.minJointConfidence
        guard let wrist = pose.point(.wrist, minConfidence: minConfidence),
              let middleMCP = pose.point(.middleMCP, minConfidence: minConfidence)
        else { return nil }

        let posture = classifier.classify(pose, previous: previous)
        let indexTip = pose.point(.indexTip, minConfidence: minConfidence)
        let thumbTip = pose.point(.thumbTip, minConfidence: minConfidence)

        let tip = indexTip ?? middleMCP
        let pinch: CGPoint
        switch (indexTip, thumbTip) {
        case let (i?, t?): pinch = CGPoint(x: (i.x + t.x) / 2, y: (i.y + t.y) / 2)
        case let (i?, nil): pinch = i
        default: pinch = tip
        }
        let palm = CGPoint(x: (wrist.x + middleMCP.x) / 2, y: (wrist.y + middleMCP.y) / 2)
        let keyJoints: [HandJoint] = [.thumbTip, .indexTip, .wrist, .middleMCP]
        let keyConfidence = keyJoints.map { pose.joints[$0]?.confidence ?? 0 }.min() ?? 0

        return HandObservation(
            chirality: pose.chirality,
            posture: posture,
            pointTip: userView(tip),
            pinchPoint: userView(pinch),
            palmCenter: userView(palm),
            confidence: pose.meanConfidence,
            keyJointConfidence: keyConfidence, wrist: userView(wrist)
        )
    }
}
