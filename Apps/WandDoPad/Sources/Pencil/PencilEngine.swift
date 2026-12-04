import UIKit
import WandDoCore

/// Apple Pencil Pro 的 Squeeze、iPad 觸控與（選配）懸浮 → Mac 指令，以及 Pencil 筆身觸覺。
///
/// 兩種瞄準方式，鎖定動作相同：
/// - **Mac 鏡頭魔杖**：筆在空中、離 iPad 很遠。Squeeze 的 `hoverPose` 是 nil，這時照常送出
///   沒有座標的 `grab`，由 Mac 鎖定「光球目前瞄準的視窗」。
/// - **iPad 觸控／懸浮**：座標經 `AVMakeRect` 算出的影像矩形正規化後送給 Mac；黑邊上的位置會被忽略。
///
/// 鎖定後，Mac 讓視窗跟著光球移動；快速揮動會排版或拋到另一個螢幕並自動解鎖。
/// 揮動由「產生位置的那一端」判定：iPad 觸控／懸浮在這裡判定（最近 100ms 速度緩衝區），
/// 鏡頭魔杖在 Mac 判定。Mac 解鎖時會用 `lockState` 通知這裡。
@MainActor
final class PencilEngine {
    enum PointerSource {
        case touch
        case hover
    }

    private static let sendInterval: TimeInterval = 1.0 / 60

    private let session: PadSession
    private let settings: PadSettings
    private weak var view: UIView?
    private var haptics: UICanvasFeedbackGenerator?

    private var tracker = FlickTracker()
    private var isGrabbed = false
    private var pointerIsActive = false
    private var lastPoint: CGPoint?
    private var lastSend: TimeInterval = 0

    init(session: PadSession, settings: PadSettings) {
        self.session = session
        self.settings = settings
        session.onLockState = { [weak self] state in self?.macLockChanged(state) }
    }

    func attach(to view: UIView) {
        self.view = view
        haptics = UICanvasFeedbackGenerator(view: view)
    }

    // MARK: 觸控與懸浮

    func pointer(_ source: PointerSource, state: UIGestureRecognizer.State, location: CGPoint, zOffset: CGFloat = 0) {
        if source == .hover && !settings.hoverEnabled { return }   // 懸浮預設關閉
        guard session.canSendPointerEvents else { return }
        let now = ProcessInfo.processInfo.systemUptime

        switch state {
        case .began, .changed:
            lastPoint = location
            if isGrabbed { tracker.record(VelocitySample(time: now, position: location)) }

            guard let mapped = map(location) else { return }
            if !mapped.isInsideVideo && !isGrabbed {
                endPointerIfNeeded(timestamp: now)   // 移到黑邊：視同離開
                return
            }
            if now - lastSend >= Self.sendInterval {
                lastSend = now
                pointerIsActive = true
                send(.hover(HoverEvent(
                    phase: .moved, position: mapped.quartz, displayID: displayID ?? 0,
                    hoverDistance: source == .hover ? Double(min(max(zOffset, 0), 1)) : 0, timestamp: now)))
            }
            // 鎖定後快揮：立刻觸發並解鎖，不需要再捏一下。
            if settings.grabMode == .toggle, isGrabbed,
               let result = tracker.peek(now: now, castTargets: castTargets) {
                fire(result, at: location, timestamp: now)
                releaseGrab(timestamp: now, pointer: location)
            }

        case .ended, .cancelled, .failed:
            // 抓取期間不送 ended：Mac 會讓光球淡出，但使用者還握著視窗。
            if !isGrabbed { endPointerIfNeeded(timestamp: now) }

        default:
            break
        }
    }

    private func endPointerIfNeeded(timestamp: TimeInterval) {
        guard pointerIsActive, let point = lastPoint, let mapped = map(point) else {
            pointerIsActive = false
            return
        }
        pointerIsActive = false
        send(.hover(HoverEvent(phase: .ended, position: mapped.quartz, displayID: displayID ?? 0, timestamp: timestamp)))
    }

    // MARK: Squeeze

    func squeeze(phase: UIPencilInteraction.Phase, location: CGPoint?, timestamp: TimeInterval) {
        guard session.canSendSqueeze else { return }

        switch settings.grabMode {
        case .hold:
            switch phase {
            case .began: beginGrab(location: location, timestamp: timestamp)
            case .ended: finishHold(timestamp: timestamp)
            case .cancelled: cancelGrab(timestamp: timestamp)
            default: break
            }
        case .toggle:
            guard phase == .began else { return }
            if isGrabbed { cancelGrab(timestamp: timestamp) } else { beginGrab(location: location, timestamp: timestamp) }
        }
    }

    /// - Parameter location: Squeeze 的 `hoverPose.location`。筆在空中（離螢幕太遠）時為 nil。
    private func beginGrab(location: CGPoint?, timestamp: TimeInterval) {
        // 只有在使用者啟用懸浮、且筆真的在影像上方時才帶座標；
        // 否則不帶座標，由 Mac 使用光球（鏡頭魔杖或最近一次觸控）目前的位置。
        let mapped = settings.hoverEnabled ? location.flatMap { map($0) } : nil
        let position = (mapped?.isInsideVideo == true) ? mapped?.quartz : nil

        tracker.configuration = settings.flickConfiguration   // 使用 HUD 滑桿的最新值
        tracker.begin()
        if let location { tracker.record(VelocitySample(time: timestamp, position: location)) }
        isGrabbed = true
        session.setGrabbed(true)
        send(.grab(GrabEvent(phase: .began, position: position, displayID: displayID ?? 0, timestamp: timestamp)))
        haptics?.alignmentOccurred(at: location ?? lastPoint ?? view?.center ?? .zero)   // 鎖定的「咔」
    }

    private func finishHold(timestamp: TimeInterval) {
        guard isGrabbed else { return }
        let point = lastPoint ?? .zero
        let result = tracker.finish(now: timestamp, castTargets: castTargets)
        if let result { fire(result, at: point, timestamp: timestamp) }
        releaseGrab(timestamp: timestamp, pointer: point)
    }

    private func cancelGrab(timestamp: TimeInterval) {
        guard isGrabbed else { return }
        tracker.cancel()
        releaseGrab(timestamp: timestamp, pointer: lastPoint ?? .zero)
    }

    /// 送出 Action 並觸發 Pencil 觸覺。
    private func fire(_ result: FlickResult, at point: CGPoint, timestamp: TimeInterval) {
        send(.action(ActionCommand(action: result.action, timestamp: timestamp)))
        haptics?.pathCompleted(at: point)
    }

    private func releaseGrab(timestamp: TimeInterval, pointer: CGPoint) {
        tracker.cancel()
        isGrabbed = false
        session.setGrabbed(false)
        let position = map(pointer)?.quartz
        send(.grab(GrabEvent(phase: .ended, position: position, displayID: displayID ?? 0, timestamp: timestamp)))
    }

    // MARK: Mac 端解鎖

    /// Mac 是鎖定狀態的唯一真相來源：快揮完成、鎖定失敗（缺權限、沒有視窗）、視窗消失都會從這裡回來。
    private func macLockChanged(_ state: LockState) {
        if !state.isLocked {
            if isGrabbed {
                tracker.cancel()
                isGrabbed = false
            }
            // 鏡頭魔杖的快揮是在 Mac 判定的，筆身觸覺要由這裡觸發。
            if state.completedAction != nil {
                haptics?.pathCompleted(at: lastPoint ?? view?.center ?? .zero)
            }
        }
    }

    // MARK: 工具

    private var displayID: DisplayID? { session.streamedDisplayID }

    private var castTargets: [FlickDirection: DisplayID] {
        guard let id = displayID else { return [:] }
        return QuartzGeometry.neighborDisplays(of: id, in: session.displays)
    }

    private func map(_ point: CGPoint) -> PencilCoordinateMapper.Mapped? {
        guard let view, let size = session.videoSize,
              let id = displayID, let display = session.displays.first(where: { $0.id == id })
        else { return nil }
        let rect = PencilCoordinateMapper.videoRect(videoSize: size, in: view.bounds)
        return PencilCoordinateMapper.map(viewPoint: point, videoRect: rect, displayBounds: display.bounds)
    }

    private func send(_ message: ControlMessage) {
        session.send(message)
    }
}

enum PencilSupport {
    /// 使用者在「設定 > Apple Pencil」把「捏」設成忽略時，App 收不到 Squeeze。
    @MainActor
    static var isSqueezeIgnored: Bool {
        UIPencilInteraction.preferredSqueezeAction == .ignore
    }
}
