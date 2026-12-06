import CoreGraphics
import Foundation
@testable import WandDoCore

/// 以幾何方式合成手：手腕 (0.5, 0.2)，掌長 0.2，手指伸直時指尖距指根 0.3。
enum PoseFactory {
    enum Finger { case extended, curled }
    enum Thumb { case out, tucked, touchingIndex, nearIndex }

    static func pose(
        index: Finger, middle: Finger, ring: Finger, little: Finger,
        thumb: Thumb = .tucked, together: Bool = true,
        chirality: Chirality? = .right, confidence: Float = 0.9
    ) -> HandPose {
        var j: [HandJoint: HandJointPoint] = [:]
        func set(_ joint: HandJoint, _ x: Double, _ y: Double) {
            j[joint] = HandJointPoint(point: CGPoint(x: x, y: y), confidence: confidence)
        }
        set(.wrist, 0.5, 0.2)
        set(.indexMCP, 0.44, 0.4); set(.middleMCP, 0.5, 0.4); set(.ringMCP, 0.56, 0.4); set(.littleMCP, 0.62, 0.38)

        func tip(_ f: Finger, mcpX: Double, mcpY: Double, tipX: Double) -> (Double, Double) {
            f == .extended ? (tipX, mcpY + 0.3) : (mcpX, mcpY + 0.02)
        }
        let indexTipX = together ? 0.47 : 0.36
        let middleTipX = together ? 0.50 : 0.56
        let ringTipX = together ? 0.53 : 0.64
        let i = tip(index, mcpX: 0.44, mcpY: 0.4, tipX: indexTipX); set(.indexTip, i.0, i.1)
        let m = tip(middle, mcpX: 0.5, mcpY: 0.4, tipX: middleTipX); set(.middleTip, m.0, m.1)
        let r = tip(ring, mcpX: 0.56, mcpY: 0.4, tipX: ringTipX); set(.ringTip, r.0, r.1)
        let l = tip(little, mcpX: 0.62, mcpY: 0.38, tipX: 0.7); set(.littleTip, l.0, l.1)

        switch thumb {
        case .out: set(.thumbTip, 0.28, 0.38)
        case .tucked: set(.thumbTip, 0.45, 0.33)
        case .touchingIndex: set(.thumbTip, i.0 + 0.02, i.1)          // 與食指尖相距 0.1 掌長
        case .nearIndex: set(.thumbTip, i.0 + 0.07, i.1)              // 0.35 掌長：在進入與離開門檻之間
        }
        return HandPose(chirality: chirality, joints: j)
    }

    static var sword: HandPose { pose(index: .extended, middle: .extended, ring: .curled, little: .curled) }
    static var openPalm: HandPose { pose(index: .extended, middle: .extended, ring: .extended, little: .extended, thumb: .out, together: false) }
    static var fist: HandPose { pose(index: .curled, middle: .curled, ring: .curled, little: .curled) }
    static var threeFingers: HandPose { pose(index: .extended, middle: .extended, ring: .extended, little: .curled) }
    static var pinch: HandPose { pose(index: .extended, middle: .curled, ring: .curled, little: .curled, thumb: .touchingIndex) }
}

/// 直接構造 `HandObservation`，用在手勢與融合測試。
func hand(
    _ posture: HandPosture, at point: CGPoint = CGPoint(x: 0.5, y: 0.4), pinchAt: CGPoint? = nil,
    palm: CGPoint? = nil, chirality: Chirality? = .right, confidence: Float = 0.9
) -> HandObservation {
    HandObservation(
        chirality: chirality, posture: posture, pointTip: point, pinchPoint: pinchAt ?? point,
        palmCenter: palm ?? CGPoint(x: point.x, y: point.y + 0.15), confidence: confidence)
}

/// 手掌中心就在 `p` 的手（黃金 4 式都用手掌中心，測試這樣寫比較直觀）。
func palmHand(
    _ posture: HandPosture, at p: CGPoint, chirality: Chirality? = .right, confidence: Float = 0.9, keyJoints: Float? = nil
) -> HandObservation {
    var h = HandObservation(
        chirality: chirality, posture: posture, pointTip: p, pinchPoint: p, palmCenter: p, confidence: confidence)
    h.keyJointConfidence = keyJoints
    return h
}

/// 以 30 Hz 餵入手勢引擎，收集動作指令。
struct EngineRunner {
    var engine: GestureEngine
    var time: TimeInterval = 0
    var log: [(time: TimeInterval, command: WandCommand)] = []

    init(configuration: GestureEngineConfiguration = GestureEngineConfiguration(), plugins: [any WandGesturePlugin]? = nil) {
        engine = plugins.map { GestureEngine(configuration: configuration, plugins: $0) } ?? GestureEngine(configuration: configuration)
    }

    mutating func run(_ duration: TimeInterval, _ selection: @autoclosure () -> HandSelection) {
        let steps = Int((duration * 30).rounded())
        for _ in 0..<max(steps, 1) {
            time += 1.0 / 30
            let commands = engine.update(selection(), now: time)
            log.append(contentsOf: commands.map { (time, $0) })
        }
    }

    /// - Parameter primary: 傳入 nil 代表沒有手。
    mutating func run(_ duration: TimeInterval, _ primary: HandObservation?, secondary: HandObservation? = nil) {
        run(duration, HandSelection(primary: primary, secondary: secondary))
    }

    var commands: [WandCommand] { log.map(\.command) }
    func count(where predicate: (WandCommand) -> Bool) -> Int { commands.filter(predicate).count }
    func has(_ command: WandCommand) -> Bool { commands.contains(command) }
    mutating func clearLog() { log.removeAll() }
}

extension WandCommand {
    var isAim: Bool { if case .aim = self { true } else { false } }
    var isGrabBegan: Bool { if case .grabBegan = self { true } else { false } }
    var isGrabMoved: Bool { if case .grabMoved = self { true } else { false } }
    var isGrabReanchor: Bool { if case .grabReanchor = self { true } else { false } }
    var isGrabEnded: Bool { if case .grabEnded = self { true } else { false } }
    var isSwipe: Bool { if case .palmSwipe = self { true } else { false } }
    var isExpandScale: Bool { if case .expandScale = self { true } else { false } }
    var isExpandEnded: Bool { if case .expandEnded = self { true } else { false } }
}
