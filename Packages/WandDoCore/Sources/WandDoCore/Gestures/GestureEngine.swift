import CoreGraphics
import Foundation

public struct GestureEngineConfiguration: Sendable, Equatable {
    public var aimStyle: AimStyle = .sword
    public var twoHandEnabled = false
    /// 單掌橫拂目前預設停用（實機體驗待後續重構，保留程式碼與測試追蹤）。
    public var palmSwipeEnabled = false
    /// 鏡頭影像寬高比（寬 ÷ 高），用來補正 x 與 y 的尺度差。
    public var aspectRatio = 1.0
    /// 姿勢要連續維持多久才算穩定。
    public var postureDebounce: TimeInterval = 0.10
    /// 辨識信心（所有關節的平均）低於這個值，視為「看不清楚」。
    public var minimumConfidence: Float = 0.35
    /// 剛放開視窗或剛結束縮放之後，不判定橫拂與散開的時間。
    public var quietAfterRelease: TimeInterval = 0.6
    /// 總覽與面板開啟之後，多久才接受確認（避免叫出它的動作本身被當成確認）。
    public var modalArmDelay: TimeInterval = 0.4
    public var overviewTimeout: TimeInterval = 12
    public var paletteTimeout: TimeInterval = 10
    public init() {}
}

/// 手勢引擎：把選好的手（`HandSelection`）整理成正規化輸入，交給外掛註冊表，輸出標準化動作。
///
/// 引擎只做三件跟「哪個手勢」無關的事：信心閘門、姿勢防抖、總覽／面板模式與一次性手勢的冷卻。
/// 所有手勢都是 `WandGesturePlugin`，預設是「黃金 4 式」：自然舉手瞄準、抓著拖鬆手放、雙手拉合、單掌橫拂。
/// 時間由呼叫端傳入，方便測試。
public struct GestureEngine: Sendable {
    public var configuration: GestureEngineConfiguration
    public private(set) var registry: GesturePluginRegistry
    public private(set) var mode: HandUIMode = .normal
    /// 辨識信心不足。
    public private(set) var isUncertain = false
    /// 主手與副手各自的穩定姿勢（給畫面標記）。
    public private(set) var primaryStablePosture: HandPosture?
    public private(set) var secondaryStablePosture: HandPosture?
    /// 視窗正被抓住（含 Apple Pencil Squeeze 鎖住）。
    public private(set) var isGrabbing = false
    /// 雙手縮放進行中。
    public private(set) var isExpanding = false
    /// 單掌橫拂已張掌準備好／正在快速橫拂中。
    public private(set) var isPalmArmed = false
    public private(set) var isSwiping = false

    private var primaryPosture = PostureDebouncer()
    private var secondaryPosture = PostureDebouncer()
    private var externalGrab = false
    private var modalSince: TimeInterval = 0
    private var quietUntil: TimeInterval = -.infinity
    private var sourceEpoch = 0

    /// 驅動的鏡頭換了：進行中的抓取與縮放以新鏡頭重新對齊。
    public mutating func noteSourceChanged() { sourceEpoch += 1 }

    /// 黃金 4 式（加上總覽與面板的確認／取消）。
    public static func goldenFour() -> [any WandGesturePlugin] {
        [AimGesture(), GrabThrowGesture(), TwoHandExpandGesture(), PalmSwipeGesture(), ModalPickGesture()]
    }

    public init(configuration: GestureEngineConfiguration = GestureEngineConfiguration(), plugins: [any WandGesturePlugin] = GestureEngine.goldenFour()) {
        self.configuration = configuration
        registry = GesturePluginRegistry(plugins)
    }

    /// 給畫面的一行提示。
    public var hint: String? { registry.hint }

    public mutating func register(_ plugin: any WandGesturePlugin) { registry.register(plugin) }

    // MARK: 外部通知

    /// 視窗被 Apple Pencil Squeeze 鎖住或放開（視窗引擎決定）。鎖住時，手只負責帶著視窗移動。
    public mutating func noteExternalGrab(_ grabbed: Bool, now: TimeInterval) {
        guard grabbed != externalGrab else { return }
        externalGrab = grabbed
        if grabbed { isGrabbing = true } else { quietUntil = now + configuration.quietAfterRelease }
    }

    /// 視窗引擎抓取失敗，或抓著的視窗被別的路徑放開（例如 iPad 送來的快揮）：手勢這邊也回到沒抓取的狀態。
    public mutating func abortGrab(now: TimeInterval) {
        registry.reset()
        isGrabbing = false
        isExpanding = false
        quietUntil = now + configuration.quietAfterRelease
    }

    /// 進入總覽或面板模式。
    public mutating func enter(_ newMode: HandUIMode, now: TimeInterval) {
        guard newMode != .normal, !isGrabbing else { return }
        mode = newMode
        modalSince = now
    }

    public mutating func exitModal(now: TimeInterval) {
        guard mode != .normal else { return }
        mode = .normal
        quietUntil = now + configuration.quietAfterRelease
    }

    /// 暫停手勢或手全部消失：清掉所有手勢的內部狀態。
    public mutating func reset() {
        registry.reset()
        primaryPosture.reset()
        secondaryPosture.reset()
        primaryStablePosture = nil
        secondaryStablePosture = nil
        isGrabbing = false
        isExpanding = false
        isPalmArmed = false
        isSwiping = false
        isUncertain = false
        externalGrab = false
        mode = .normal
    }

    // MARK: 每一幀

    public mutating func update(_ selection: HandSelection, now: TimeInterval) -> [WandCommand] {
        var commands: [WandCommand] = []
        let minimum = configuration.minimumConfidence

        // 信心閘門：信心不足的手一律當作「沒有可用的手」，不拿來做任何動作；
        // 但這不是「手離開」，所以不會讓光球淡出，抓著的視窗也維持原位。
        let rawPrimary = selection.primary
        let primary = rawPrimary.flatMap { $0.confidence >= minimum ? $0 : nil }
        let uncertainNow = rawPrimary != nil && primary == nil
        if uncertainNow != isUncertain {
            isUncertain = uncertainNow
            commands.append(.uncertain(uncertainNow))
        }
        let secondary = configuration.twoHandEnabled ? selection.secondary.flatMap { $0.confidence >= minimum ? $0 : nil } : nil

        // 縮放期間，看不清關節的姿勢不能累計成「張開手」，否則恢復追蹤時會立刻誤放。
        func posture(_ hand: HandObservation?) -> HandPosture? {
            guard let hand else { return nil }
            if isExpanding && !hand.keyJointsClear(minimum: minimum) { return nil }
            return hand.posture
        }
        let pStable = primaryPosture.feed(posture(primary), now: now, debounce: configuration.postureDebounce)
        let sStable = secondaryPosture.feed(posture(secondary), now: now, debounce: configuration.postureDebounce)
        primaryStablePosture = primary == nil ? nil : pStable
        secondaryStablePosture = secondary == nil ? nil : sStable

        func hand(_ o: HandObservation?, _ stable: HandPosture?) -> GestureHand? {
            o.map { GestureHand(observation: $0, stablePosture: stable, keyJointsClear: $0.keyJointsClear(minimum: minimum)) }
        }
        let timeout = mode == .overview ? configuration.overviewTimeout : configuration.paletteTimeout
        let input = GestureInput(
            now: now, primary: hand(primary, pStable), secondary: hand(secondary, sStable), isUncertain: uncertainNow,
            twoHandEnabled: configuration.twoHandEnabled, penMode: configuration.aimStyle == .free,
            aspectRatio: configuration.aspectRatio, minimumConfidence: minimum,
            mode: mode, modalSince: modalSince, modalTimeout: timeout, modalArmDelay: configuration.modalArmDelay,
            externalGrab: externalGrab, quietUntil: quietUntil, sourceEpoch: sourceEpoch,
            palmSwipeEnabled: configuration.palmSwipeEnabled)

        let produced = registry.update(input)
        let palm = registry.plugins.compactMap { $0 as? PalmSwipeGesture }.first
        isPalmArmed = palm?.isArmed ?? false
        isSwiping = palm?.isSwiping ?? false
        for command in produced {
            switch command {
            case .grabBegan:
                isGrabbing = true
            case .grabEnded:
                isGrabbing = externalGrab
                quietUntil = now + configuration.quietAfterRelease
            case .expandBegan:
                isExpanding = true
            case .expandEnded:
                isExpanding = false
                quietUntil = now + configuration.quietAfterRelease
            case .missionControl:
                enter(.overview, now: now)
            case .confirm, .cancel:
                exitModal(now: now)
            default:
                break
            }
        }
        commands.append(contentsOf: produced)
        return commands
    }
}
