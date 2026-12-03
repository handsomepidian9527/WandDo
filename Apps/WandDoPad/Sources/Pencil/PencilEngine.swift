import UIKit
import WandDoCore

/// Apple Pencil Pro 的 Hover / Squeeze → Mac 指令，以及 Pencil 筆身觸覺。
///
/// - 座標：視圖座標 → `AVMakeRect` 算出的影像矩形 → 正規化 → Mac 的 Quartz 座標。黑邊上的懸浮會被忽略。
/// - 按住模式：Squeeze `.began` 開始記錄最近 100ms 的速度，`.ended` 判定 Flick / Cast。
///   即使快甩抬筆造成 Hover 中斷，緩衝區裡的樣本仍然有效。
/// - 鎖定模式：捏一下抓住，之後只要快甩就立刻觸發；再捏一下取消。
@MainActor
final class PencilEngine {
    private static let hoverSendInterval: TimeInterval = 1.0 / 60

    private let session: PadSession
    private let settings: PadSettings
    private weak var view: UIView?
    private var haptics: UICanvasFeedbackGenerator?

    private var tracker = FlickTracker()
    private var isGrabbed = false
    private var hoverIsActive = false
    private var lastHoverPoint: CGPoint?
    private var lastHoverSend: TimeInterval = 0

    init(session: PadSession, settings: PadSettings) {
        self.session = session
        self.settings = settings
    }

    func attach(to view: UIView) {
        self.view = view
        haptics = UICanvasFeedbackGenerator(view: view)
    }

    // MARK: Hover

    func hover(state: UIGestureRecognizer.State, location: CGPoint, zOffset: CGFloat) {
        guard session.canSendPencilEvents else { return }
        let now = ProcessInfo.processInfo.systemUptime

        switch state {
        case .began, .changed:
            lastHoverPoint = location
            if isGrabbed { tracker.record(VelocitySample(time: now, position: location)) }

            guard let mapped = map(location) else { return }
            if !mapped.isInsideVideo && !isGrabbed {
                endHoverIfNeeded(timestamp: now)   // 移到黑邊：視同離開
                return
            }
            if now - lastHoverSend >= Self.hoverSendInterval {
                lastHoverSend = now
                hoverIsActive = true
                send(.hover(HoverEvent(
                    phase: .moved, position: mapped.quartz, displayID: displayID ?? 0,
                    hoverDistance: Double(min(max(zOffset, 0), 1)), timestamp: now)))
            }
            if settings.grabMode == .toggle, isGrabbed,
               let result = tracker.peek(now: now, castTargets: castTargets) {
                fire(result, at: location, timestamp: now)
                releaseGrab(at: location, timestamp: now)
            }

        case .ended, .cancelled, .failed:
            // 抓取期間不送 ended：Mac 會很快淡出光球，但使用者還握著視窗。
            if !isGrabbed { endHoverIfNeeded(timestamp: now) }

        default:
            break
        }
    }

    private func endHoverIfNeeded(timestamp: TimeInterval) {
        guard hoverIsActive, let point = lastHoverPoint, let mapped = map(point) else {
            hoverIsActive = false
            return
        }
        hoverIsActive = false
        send(.hover(HoverEvent(phase: .ended, position: mapped.quartz, displayID: displayID ?? 0, timestamp: timestamp)))
    }

    // MARK: Squeeze

    /// - Parameter timestamp: `Squeeze.timestamp`（系統開機後秒數），與 Hover 樣本使用同一個時間基準。
    func squeeze(phase: UIPencilInteraction.Phase, location: CGPoint?, timestamp: TimeInterval) {
        guard session.canSendPencilEvents else { return }
        let now = timestamp
        let point = location ?? lastHoverPoint ?? .zero

        switch settings.grabMode {
        case .hold:
            switch phase {
            case .began: beginGrab(at: point, timestamp: now)
            case .ended: finishHold(at: point, timestamp: now)
            case .cancelled: cancelGrab(at: point, timestamp: now)
            default: break
            }
        case .toggle:
            guard phase == .began else { return }
            if isGrabbed { cancelGrab(at: point, timestamp: now) } else { beginGrab(at: point, timestamp: now) }
        }
    }

    private func beginGrab(at point: CGPoint, timestamp: TimeInterval) {
        guard let mapped = map(point) else { return }
        tracker.configuration = settings.flickConfiguration   // 使用 HUD 滑桿的最新值
        tracker.begin()
        tracker.record(VelocitySample(time: timestamp, position: point))
        isGrabbed = true
        session.setGrabbed(true)
        send(.grab(GrabEvent(phase: .began, position: mapped.quartz, displayID: displayID ?? 0, timestamp: timestamp)))
        haptics?.alignmentOccurred(at: point)   // 鎖定視窗的「咔」
    }

    private func finishHold(at point: CGPoint, timestamp: TimeInterval) {
        guard isGrabbed else { return }
        let result = tracker.finish(now: timestamp, castTargets: castTargets)
        if let result { fire(result, at: point, timestamp: timestamp) }
        releaseGrab(at: point, timestamp: timestamp)
    }

    private func cancelGrab(at point: CGPoint, timestamp: TimeInterval) {
        guard isGrabbed else { return }
        tracker.cancel()
        releaseGrab(at: point, timestamp: timestamp)
    }

    /// 送出 Action 並觸發 Pencil 觸覺。
    private func fire(_ result: FlickResult, at point: CGPoint, timestamp: TimeInterval) {
        send(.action(ActionCommand(action: result.action, timestamp: timestamp)))
        haptics?.pathCompleted(at: point)
    }

    private func releaseGrab(at point: CGPoint, timestamp: TimeInterval) {
        tracker.cancel()
        isGrabbed = false
        session.setGrabbed(false)
        let position = map(point)?.quartz ?? .zero
        send(.grab(GrabEvent(phase: .ended, position: position, displayID: displayID ?? 0, timestamp: timestamp)))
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
