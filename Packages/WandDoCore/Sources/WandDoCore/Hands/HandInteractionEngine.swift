import CoreGraphics
import Foundation

public enum HandUnlockReason: String, Sendable, Equatable {
    /// 五指張開。
    case openPalm
    /// 再次捏合。
    case pinch
    /// 手消失超過遮蔽寬限期。
    case handLost
}

public enum HorizontalDirection: String, Sendable, Equatable {
    case left
    case right
}

/// 手勢狀態機輸出的高階事件。位置一律是使用者視角空間。
public enum HandInteractionEvent: Equatable, Sendable {
    /// 瞄準：光球應該在這裡。
    case aim(CGPoint)
    /// 手離開了（未鎖定時）：光球可以淡出。
    case aimLost
    /// 鎖定光球瞄準的視窗。位置取捏合動作開始前的瞄準位置（捏合本身會讓指尖晃動）。
    case lock(at: CGPoint)
    /// 以目前的指標位置重新對齊拖曳（視窗不動，只重算抓取偏移）。鎖定後第一幀、
    /// 遮蔽後重新出現、或追蹤點改變時發出，避免視窗瞬間跳走。
    case reanchor(CGPoint)
    /// 已鎖定：視窗應該跟著這個位置移動。
    case drag(CGPoint)
    case unlock(HandUnlockReason)
    /// 視窗散開（Mission Control）。
    case scatter
    /// 切換桌面。方向是「要去的那一邊」。
    case switchSpace(HorizontalDirection)
    case resizeBegan
    /// 縮放倍率（相對於開始時）。
    case resize(scale: Double)
    case resizeEnded
    /// 辨識信心不足（手遮住、太暗、太遠）。進入不確定狀態時為 true，恢復時為 false。
    /// 不確定時狀態機不會鎖定、解鎖、拖曳或觸發任何動作，只維持目前的預覽。
    case uncertain(Bool)
    /// 張掌停留：叫出浮動控制面板。引擎已進入面板模式。
    case openPalette
    /// 總覽或面板中，捏合＝確認目前指到的項目。引擎已回到一般模式。
    case confirm
    /// 總覽或面板中，張掌或握拳＝取消（或逾時）。引擎已回到一般模式。
    case cancel
}

/// 手勢的「操作模式」。同一個手勢在不同模式下代表不同意圖，所以先看模式，再看手勢，
/// 才不會所有手勢隨時互相競爭。
public enum HandUIMode: Sendable, Equatable {
    /// 一般：瞄準、鎖定、拖曳、散開、切桌面。
    case normal
    /// 視窗總覽（Mission Control）開啟中：用手指向要啟用的視窗，捏合確認。
    case overview
    /// 浮動面板開啟中：用手指向項目，捏合確認。
    case palette
}

/// 給畫面顯示用的目前階段。
/// 雙手縮放走到哪一步（給畫面提示用）。只有雙手模式且已抓取時才不是 `.off`。
public enum TwoHandStatus: Sendable, Equatable {
    case off
    /// 已抓取，畫面中還沒有另一隻手。
    case waitingForSecondHand
    /// 另一隻手在畫面中，但關鍵點（拇指、食指）看不清楚。
    case secondHandUnclear
    /// 雙手就緒：兩隻手都捏合就開始縮放。
    case ready
    /// 兩手都捏合了，但靠得太近，倍率會亂跳，所以還不開始。
    case handsTooClose
    /// 縮放中。倍率相對於開始縮放時。
    case resizing(scale: Double)
    /// 縮放中有一隻手暫時看不清楚：尺寸維持不動，回來後以目前尺寸重新對齊。
    case holding

    public var text: String? {
        switch self {
        case .off: nil
        case .waitingForSecondHand: "已抓取・等待另一隻手"
        case .secondHandUnclear: "另一隻手暫時看不清楚"
        case .ready: "雙手就緒・兩手捏合開始縮放"
        case .handsTooClose: "兩手太近・拉開一點再捏"
        case .resizing(let scale): "縮放中 \(Int((scale * 100).rounded()))%・放開任一手結束"
        case .holding: "另一隻手暫時看不清楚・尺寸維持"
        }
    }
}

public enum HandPhase: Sendable, Equatable {
    case idle
    case uncertain
    case aiming
    case locked
    case resizing
    case overview
    case palette
}

public struct HandInteractionConfiguration: Sendable, Equatable {
    public var aimStyle: AimStyle = .sword
    public var twoHandEnabled = false
    /// 影像寬高比（寬 ÷ 高），用來補正距離。
    public var aspectRatio = 1.0

    /// 姿勢需要連續維持這麼久才算數，過濾單幀的誤判。
    public var postureDebounce: TimeInterval = 0.10
    /// 鎖定後，手被遮蔽或移出畫面這麼久之內**絕不**自動解鎖。
    public var occlusionGrace: TimeInterval = 1.5
    /// 兩次鎖定／解鎖之間的最短間隔。
    public var lockCooldown: TimeInterval = 0.5
    /// 取捏合開始前多久的瞄準位置當作鎖定位置。
    public var preLockLookback: TimeInterval = 0.15
    /// 捏合時，最近一次瞄準不能超過這麼久之前，否則不算「瞄準之後捏合」。
    public var maxAimToLockGap: TimeInterval = 0.8
    /// 手消失這麼久之後才發出 `aimLost`。
    public var aimLostDelay: TimeInterval = 0.3
    /// 手消失超過這麼久再出現，視為遮蔽後回來，需要重新對齊拖曳。
    public var reappearGap: TimeInterval = 0.25

    // 握拳 → 張開（散開）
    public var fistMinimumDuration: TimeInterval = 0.2
    public var fistToOpenMaximum: TimeInterval = 0.6
    public var scatterCooldown: TimeInterval = 1.5

    // 三指橫揮（切桌面）
    public var swipeWindow: TimeInterval = 0.4
    public var swipeMinimumDistance = 0.22
    public var swipeMinimumDuration: TimeInterval = 0.12
    public var swipeCooldown: TimeInterval = 1.0

    // 雙手
    /// 已不使用（保留給既有設定相容）。雙手縮放改成「兩手都捏著就開始」，不再有等待窗口。
    public var pairWindow: TimeInterval = 0.25
    /// 兩手張掌向外推：距離至少要增加這麼多，且在這段時間內。
    public var twoHandScatterGrowth = 0.25
    public var twoHandScatterWindow: TimeInterval = 0.5
    /// 縮放結束後，這段時間內的捏合不當成解鎖。
    public var postResizeQuiet: TimeInterval = 0.6
    /// 手被遮蔽後重新出現，這段時間內的捏合不當成解鎖（手還捏著，只是重新被偵測到）。
    public var reappearQuiet: TimeInterval = 0.5

    /// 辨識信心（所有關節的平均）低於這個值，視為「不確定」。
    public var minimumConfidence: Float = 0.35

    /// 縮放中，一隻手消失或看不清楚最多這麼久，尺寸維持不動；超過才結束縮放（仍維持抓取）。
    public var resizeHandGrace: TimeInterval = 0.6
    /// 雙手模式：另一隻手在這段時間內出現過，就算「在畫面中」，此時再捏一次不會放開視窗。
    public var secondHandPresence: TimeInterval = 0.6
    // 浮動面板與總覽
    /// 張掌停留多久叫出面板。
    public var paletteHold: TimeInterval = 0.7
    /// 張掌停留期間，手掌最多可以移動多遠（使用者視角空間）。超過就視為在揮手，重新計時。
    public var paletteHoldMaxDrift = 0.12
    /// 總覽與面板開啟之後，多久才接受確認或取消（避免開啟的動作本身被當成確認）。
    public var modalArmDelay: TimeInterval = 0.4
    public var overviewTimeout: TimeInterval = 12
    public var paletteTimeout: TimeInterval = 10
    /// 關閉面板之後，這段時間內不會再次叫出。
    public var paletteCooldown: TimeInterval = 0.8

    public init() {}
}

/// 手勢互動狀態機（純邏輯，時間由呼叫端傳入，方便測試）。
///
/// 文法：
/// - **瞄準**：劍指（或自由指向）移動光球。
/// - **鎖定**：瞄準之後拇指與食指捏合；Apple Pencil Pro 的空中 Squeeze 由 `noteExternalLock` 通知。
/// - **解鎖**：五指張開、再次捏合、完成快揮（由外部通知）。手消失不會立刻解鎖，
///   超過 `occlusionGrace`（1.5 秒）才解鎖。
/// - **散開**：握拳後五指張開（或雙手張掌向外推）。
/// - **切桌面**：三指併攏橫揮。
/// - **雙手縮放**：已鎖定時，雙手同時捏合並拉開或靠攏。
public struct HandInteractionEngine: Sendable {
    public var configuration: HandInteractionConfiguration
    public private(set) var isLocked = false
    public private(set) var isResizing = false
    public private(set) var mode: HandUIMode = .normal
    /// 辨識信心不足。
    public private(set) var isUncertain = false
    /// 捏合動作正在形成（已經開始捏，但還沒穩定到足以鎖定）。畫面用來顯示「準備抓取」。
    public private(set) var isPinchPending = false
    /// 雙手縮放的進度。
    public private(set) var twoHandStatus: TwoHandStatus = .off
    /// 主手與副手各自的穩定姿勢（給畫面標記）。
    public private(set) var primaryStablePosture: HandPosture?
    public private(set) var secondaryStablePosture: HandPosture?

    public var phase: HandPhase {
        if isUncertain { return .uncertain }
        if isResizing { return .resizing }
        if isLocked { return .locked }
        switch mode {
        case .overview: return .overview
        case .palette: return .palette
        case .normal: return aimActive ? .aiming : .idle
        }
    }

    // 姿勢穩定化
    private var primaryPosture = PostureDebouncer()
    private var secondaryPosture = PostureDebouncer()
    private var previousPrimary: HandPosture?
    private var previousPinchCount = 0

    // 手的出現與消失
    private var lastPrimarySeen: TimeInterval?
    private var aimActive = false

    // 瞄準歷史
    private var aimHistory: [(time: TimeInterval, point: CGPoint)] = []
    private var lastAimTime: TimeInterval?

    // 鎖定
    private var lockedAt: TimeInterval = -.infinity
    private var lastUnlock: TimeInterval = -.infinity
    private var handDriven = true
    private var needsReanchor = false
    private var dragUsesPinch: Bool?
    private var pendingUnlockSince: TimeInterval?
    private var suppressPinchUntil: TimeInterval = -.infinity

    // 縮放
    private var resizeStartDistance = 0.0
    private var lastResizeEnd: TimeInterval = -.infinity
    private var resizeLastScale = 1.0
    private var resizeHoldSince: TimeInterval?
    private var resizeNeedsRebase = false
    private var lastSecondarySeen: TimeInterval = -.infinity

    // 面板與總覽
    private var modalSince: TimeInterval = 0
    private var modalArmed = false
    private var palmHoldStart: TimeInterval?
    private var palmHoldAnchor = CGPoint.zero
    /// 要先離開張掌姿勢（解鎖、散開、關閉面板之後），才會重新開始計算「張掌停留」。
    private var palmHoldArmed = true
    private var lastPaletteClose: TimeInterval = -.infinity
    private var lastFistTime: TimeInterval = -.infinity

    // 散開與切桌面
    private var fistStart: TimeInterval?
    private var fistLast: TimeInterval?
    private var lastScatter: TimeInterval = -.infinity
    private var swipeSamples: [(time: TimeInterval, point: CGPoint)] = []
    private var lastSwipe: TimeInterval = -.infinity
    private var palmDistances: [(time: TimeInterval, distance: Double)] = []

    public init(configuration: HandInteractionConfiguration = HandInteractionConfiguration()) {
        self.configuration = configuration
    }

    /// 純手勢捏合（鎖定／解鎖）只在劍指模式啟用。
    /// 持筆模式下，握筆本身就是拇指與食指捏著筆身，看起來和「捏合」一模一樣，
    /// 所以改由 Apple Pencil Squeeze 負責鎖定與解鎖。
    private var pinchGesturesEnabled: Bool { configuration.aimStyle == .sword }

    // MARK: 外部通知

    /// 鎖定狀態由 Mac 的視窗引擎決定（Squeeze 鎖定、快揮完成後自動解鎖、鎖定失敗）。同步到這裡。
    public mutating func noteExternalLock(_ locked: Bool, now: TimeInterval) {
        if locked && !isLocked {
            isLocked = true
            lockedAt = now
            // 鎖定當下手還在畫面中，才算「手驅動的鎖定」；否則不會因為沒有手而自動解鎖。
            handDriven = lastPrimarySeen.map { now - $0 < 0.6 } ?? false
            needsReanchor = true
            dragUsesPinch = nil
            pendingUnlockSince = nil
        } else if !locked && isLocked {
            resetLockState()
            lastUnlock = now
        }
    }

    /// 驅動的鏡頭換了（雙鏡頭）：兩個鏡頭的座標沒有互相校正，縮放要以新鏡頭的距離重新對齊，拖曳也要重新對齊。
    public mutating func noteSourceChanged() {
        if isResizing { resizeNeedsRebase = true }
        if isLocked { needsReanchor = true }
    }

    /// 進入總覽或面板模式。已鎖定時不會進入（先解鎖才能叫出）。
    public mutating func enter(_ newMode: HandUIMode, now: TimeInterval) {
        guard newMode != .normal, !isLocked else { return }
        mode = newMode
        modalSince = now
        modalArmed = false
    }

    /// 離開總覽或面板。
    public mutating func exitModal(now: TimeInterval) {
        guard mode != .normal else { return }
        if mode == .palette { lastPaletteClose = now }
        mode = .normal
        palmHoldArmed = false
        palmHoldStart = nil
    }

    private mutating func resetLockState() {
        isLocked = false
        isResizing = false
        pendingUnlockSince = nil
        suppressPinchUntil = -.infinity
        needsReanchor = false
        dragUsesPinch = nil
        aimActive = false
        aimHistory.removeAll()
        lastAimTime = nil
    }

    // MARK: 每一幀

    public mutating func update(_ selection: HandSelection, now: TimeInterval) -> [HandInteractionEvent] {
        var events: [HandInteractionEvent] = []

        // 信心閘門：信心不足的手一律當作「沒有可用的手」，不拿來做任何動作；
        // 但這不是「手離開」，所以不會讓光球淡出，鎖定的視窗也維持原位。
        let rawPrimary = selection.primary
        let minimum = configuration.minimumConfidence
        let primary = rawPrimary.flatMap { $0.confidence >= minimum ? $0 : nil }
        let uncertainNow = rawPrimary != nil && primary == nil
        if uncertainNow != isUncertain {
            isUncertain = uncertainNow
            events.append(.uncertain(uncertainNow))
        }
        let rawSecondary = configuration.twoHandEnabled ? selection.secondary : nil
        if rawSecondary != nil { lastSecondarySeen = now }
        let secondary = rawSecondary.flatMap { $0.confidence >= minimum ? $0 : nil }
        let pStable = primaryPosture.feed(primary?.posture, now: now, debounce: configuration.postureDebounce)
        let sStable = secondaryPosture.feed(secondary?.posture, now: now, debounce: configuration.postureDebounce)
        primaryStablePosture = primary == nil ? nil : pStable
        secondaryStablePosture = secondary == nil ? nil : sStable
        let gapBefore = lastPrimarySeen.map { now - $0 }
        if primary != nil { lastPrimarySeen = now }

        isPinchPending = primary?.posture == .pinch && pStable != .pinch
        if pStable == .fist { lastFistTime = now }

        if isLocked {
            updateLocked(primary: primary, secondary: secondary, pStable: pStable, sStable: sStable, gapBefore: gapBefore, now: now, events: &events)
            twoHandStatus = currentTwoHandStatus(primary: primary, rawSecondary: rawSecondary, secondary: secondary, pStable: pStable, sStable: sStable, now: now)
        } else if mode != .normal {
            updateModal(primary: primary, pStable: pStable, now: now, events: &events)
        } else {
            updateUnlocked(primary: primary, secondary: secondary, pStable: pStable, sStable: sStable, now: now, events: &events)
        }

        if !isLocked { twoHandStatus = .off }
        previousPrimary = pStable
        previousPinchCount = pinchCount(pStable, sStable)
        return events
    }

    private func currentTwoHandStatus(
        primary: HandObservation?, rawSecondary: HandObservation?, secondary: HandObservation?,
        pStable: HandPosture?, sStable: HandPosture?, now: TimeInterval
    ) -> TwoHandStatus {
        guard configuration.twoHandEnabled, isLocked else { return .off }
        if isResizing { return resizeHoldSince == nil ? .resizing(scale: resizeLastScale) : .holding }
        if rawSecondary == nil {
            return now - lastSecondarySeen <= configuration.secondHandPresence ? .secondHandUnclear : .waitingForSecondHand
        }
        guard let secondary, secondary.keyJointsClear(minimum: configuration.minimumConfidence) else { return .secondHandUnclear }
        if let primary, pStable == .pinch, sStable == .pinch,
           TwoHandResize.distance(primary.pinchPoint, secondary.pinchPoint, aspectRatio: configuration.aspectRatio) < TwoHandResize.minimumStartDistance {
            return .handsTooClose
        }
        return .ready
    }

    private func pinchCount(_ p: HandPosture?, _ s: HandPosture?) -> Int {
        (p == .pinch ? 1 : 0) + (s == .pinch ? 1 : 0)
    }

    // MARK: 已鎖定

    private mutating func updateLocked(
        primary: HandObservation?, secondary: HandObservation?, pStable: HandPosture?, sStable: HandPosture?,
        gapBefore: TimeInterval?, now: TimeInterval, events: inout [HandInteractionEvent]
    ) {
        // 手被遮蔽或移出畫面：寬限期內絕不取消鎖定。
        guard let primary else {
            let absent = now - (lastPrimarySeen ?? lockedAt)
            if handDriven && absent > configuration.occlusionGrace {
                unlock(.handLost, now: now, events: &events)
                return
            }
            if isResizing { holdResize(now: now, events: &events) }
            return
        }
        if let gap = gapBefore, gap > configuration.reappearGap {
            needsReanchor = true
            suppressPinchUntil = now + configuration.reappearQuiet
        }

        // 明確的解鎖訊號：五指張開。
        if pStable == .openPalm {
            unlock(.openPalm, now: now, events: &events)
            return
        }

        let minimum = configuration.minimumConfidence

        // 縮放進行中
        if isResizing {
            // 任一隻手不見或關鍵點看不清楚：尺寸維持不動，短暫寬限後才結束縮放。
            guard let secondary, primary.keyJointsClear(minimum: minimum), secondary.keyJointsClear(minimum: minimum) else {
                holdResize(now: now, events: &events)
                return
            }
            resizeHoldSince = nil
            if pStable != .pinch || sStable != .pinch {
                endResize(now: now, events: &events)       // 放開任一隻手的捏合＝結束縮放，繼續抓著拖曳
            } else {
                let d = TwoHandResize.distance(primary.pinchPoint, secondary.pinchPoint, aspectRatio: configuration.aspectRatio)
                if resizeNeedsRebase {
                    // 手剛回來（或換了鏡頭）：以「目前距離 ↔ 目前倍率」重新對齊，尺寸不會跳。
                    resizeNeedsRebase = false
                    if d >= TwoHandResize.minimumStartDistance { resizeStartDistance = d / max(resizeLastScale, 1e-3) }
                }
                let scale = TwoHandResize.scale(
                    startDistance: resizeStartDistance, a: primary.pinchPoint, b: secondary.pinchPoint,
                    aspectRatio: configuration.aspectRatio)
                resizeLastScale = scale
                events.append(.resize(scale: scale))
            }
            return
        }

        let quiet = now - lockedAt >= configuration.lockCooldown && now >= suppressPinchUntil

        if configuration.twoHandEnabled {
            // 兩隻手都捏著（不論先後）＝開始縮放。沒有時間窗口要猜。
            if quiet, pStable == .pinch, sStable == .pinch,
               let secondary, secondary.keyJointsClear(minimum: minimum),
               startResize(primary: primary, secondary: secondary, now: now, events: &events) {
                return
            }
            // 再捏一次放開：只有「另一隻手不在畫面中」時才算。另一隻手在的時候，捏合是為了縮放，要放開請張開手掌。
            let secondHandAround = now - lastSecondarySeen <= configuration.secondHandPresence
            if pinchGesturesEnabled, !secondHandAround, pStable == .pinch, previousPrimary != .pinch,
               quiet, now - lastResizeEnd >= configuration.postResizeQuiet {
                unlock(.pinch, now: now, events: &events)
                return
            }
        } else {
            let count = pinchCount(pStable, sStable)
            if pinchGesturesEnabled, count > previousPinchCount, quiet, now - lastResizeEnd >= configuration.postResizeQuiet {
                unlock(.pinch, now: now, events: &events)
                return
            }
        }


        // 拖曳：捏合中用捏合點，其他姿勢用食指尖。追蹤點改變時重新對齊，視窗才不會跳。
        let usePinch = pStable == .pinch
        if dragUsesPinch != usePinch {
            if dragUsesPinch != nil { needsReanchor = true }
            dragUsesPinch = usePinch
        }
        let point = usePinch ? primary.pinchPoint : primary.pointTip
        if needsReanchor {
            needsReanchor = false
            events.append(.reanchor(point))
        }
        events.append(.drag(point))
    }

    private mutating func startResize(primary: HandObservation, secondary: HandObservation?, now: TimeInterval, events: inout [HandInteractionEvent]) -> Bool {
        guard let secondary else { return false }
        let d = TwoHandResize.distance(primary.pinchPoint, secondary.pinchPoint, aspectRatio: configuration.aspectRatio)
        guard d >= TwoHandResize.minimumStartDistance else { return false }
        resizeStartDistance = d
        resizeLastScale = 1
        resizeHoldSince = nil
        resizeNeedsRebase = false
        isResizing = true
        pendingUnlockSince = nil
        events.append(.resizeBegan)
        return true
    }

    /// 縮放中有一隻手暫時不能用：維持尺寸，超過寬限才結束縮放。
    private mutating func holdResize(now: TimeInterval, events: inout [HandInteractionEvent]) {
        resizeNeedsRebase = true
        if resizeHoldSince == nil { resizeHoldSince = now }
        if let since = resizeHoldSince, now - since > configuration.resizeHandGrace {
            endResize(now: now, events: &events)
        }
    }

    private mutating func endResize(now: TimeInterval, events: inout [HandInteractionEvent]) {
        isResizing = false
        resizeHoldSince = nil
        resizeNeedsRebase = false
        lastResizeEnd = now
        needsReanchor = true
        events.append(.resizeEnded)
    }

    private mutating func unlock(_ reason: HandUnlockReason, now: TimeInterval, events: inout [HandInteractionEvent]) {
        if isResizing { events.append(.resizeEnded) }
        resetLockState()
        lastUnlock = now
        palmHoldArmed = false      // 解鎖的張掌不能順便叫出面板
        palmHoldStart = nil
        events.append(.unlock(reason))
    }

    // MARK: 未鎖定

    private mutating func updateUnlocked(
        primary: HandObservation?, secondary: HandObservation?, pStable: HandPosture?, sStable: HandPosture?,
        now: TimeInterval, events: inout [HandInteractionEvent]
    ) {
        if let primary {
            // 瞄準
            let aiming: Bool
            switch configuration.aimStyle {
            case .sword: aiming = pStable == .point
            case .free: aiming = pStable.map { ![.fist, .openPalm, .threeFingers].contains($0) } ?? false
            }
            if aiming {
                let point = configuration.aimStyle == .sword ? primary.pointTip : primary.pinchPoint
                events.append(.aim(point))
                aimHistory.append((now, point))
                aimHistory.removeAll { now - $0.time > 1.0 }
                lastAimTime = now
                aimActive = true
            }

            // 瞄準之後捏合 → 鎖定
            if pinchGesturesEnabled, pStable == .pinch, previousPrimary != .pinch,
               let lastAim = lastAimTime, now - lastAim <= configuration.maxAimToLockGap,
               now - lastUnlock >= configuration.lockCooldown {
                let target = now - configuration.preLockLookback
                let point = aimHistory.last(where: { $0.time <= target })?.point ?? aimHistory.last?.point
                if let point {
                    isLocked = true
                    lockedAt = now
                    handDriven = true
                    needsReanchor = true
                    dragUsesPinch = nil
                    events.append(.lock(at: point))
                    return
                }
            }
        } else if aimActive, !isUncertain, let seen = lastPrimarySeen, now - seen > configuration.aimLostDelay {
            aimActive = false
            events.append(.aimLost)
        }

        detectPaletteHold(primary: primary, pStable: pStable, now: now, events: &events)
        detectFistToOpen(pStable: pStable, now: now, events: &events)
        detectThreeFingerSwipe(primary: primary, pStable: pStable, now: now, events: &events)
        detectTwoHandScatter(primary: primary, secondary: secondary, pStable: pStable, sStable: sStable, now: now, events: &events)
    }

    /// 握拳（至少 `fistMinimumDuration`）後，在 `fistToOpenMaximum` 內五指張開 → 散開。
    private mutating func detectFistToOpen(pStable: HandPosture?, now: TimeInterval, events: inout [HandInteractionEvent]) {
        if pStable == .fist {
            if fistStart == nil { fistStart = now }
            fistLast = now
        } else if let last = fistLast, let start = fistStart {
            if pStable == .openPalm, last - start >= configuration.fistMinimumDuration,
               now - last <= configuration.fistToOpenMaximum, now - lastScatter >= configuration.scatterCooldown {
                events.append(.scatter)
                lastScatter = now
                fistStart = nil
                fistLast = nil
                beginOverviewMode(now: now)
            } else if now - last > configuration.fistToOpenMaximum {
                fistStart = nil
                fistLast = nil
            }
        }
    }

    /// 三指併攏橫向移動 → 切換桌面。
    private mutating func detectThreeFingerSwipe(primary: HandObservation?, pStable: HandPosture?, now: TimeInterval, events: inout [HandInteractionEvent]) {
        guard pStable == .threeFingers, let primary else {
            swipeSamples.removeAll()
            return
        }
        swipeSamples.append((now, primary.palmCenter))
        swipeSamples.removeAll { now - $0.time > configuration.swipeWindow }
        guard swipeSamples.count >= 3, let first = swipeSamples.first, let last = swipeSamples.last else { return }

        let dx = Double(last.point.x - first.point.x)
        let dy = Double(last.point.y - first.point.y) / configuration.aspectRatio   // 與 x 同尺度
        let duration = last.time - first.time
        if duration >= configuration.swipeMinimumDuration,
           abs(dx) >= configuration.swipeMinimumDistance,
           abs(dy) <= abs(dx) * 0.6,
           now - lastSwipe >= configuration.swipeCooldown {
            events.append(.switchSpace(dx > 0 ? .right : .left))
            lastSwipe = now
            swipeSamples.removeAll()
        }
    }

    /// 雙手張掌向外推 → 散開。
    private mutating func detectTwoHandScatter(
        primary: HandObservation?, secondary: HandObservation?, pStable: HandPosture?, sStable: HandPosture?,
        now: TimeInterval, events: inout [HandInteractionEvent]
    ) {
        guard configuration.twoHandEnabled, pStable == .openPalm, sStable == .openPalm, let primary, let secondary else {
            palmDistances.removeAll()
            return
        }
        let d = TwoHandResize.distance(primary.palmCenter, secondary.palmCenter, aspectRatio: configuration.aspectRatio)
        palmDistances.append((now, d))
        palmDistances.removeAll { now - $0.time > configuration.twoHandScatterWindow }
        guard let smallest = palmDistances.map(\.distance).min() else { return }
        if d - smallest >= configuration.twoHandScatterGrowth, now - lastScatter >= configuration.scatterCooldown {
            events.append(.scatter)
            lastScatter = now
            palmDistances.removeAll()
            beginOverviewMode(now: now)
        }
    }

    /// 散開（Mission Control）之後進入總覽模式：之後可以用手指向視窗、捏合啟用。
    private mutating func beginOverviewMode(now: TimeInterval) {
        mode = .overview
        modalSince = now
        modalArmed = false
        palmHoldArmed = false
        palmHoldStart = nil
    }

    /// 張掌停留 → 叫出面板。
    ///
    /// 為了不和其他手勢搶：
    /// - 必須先離開過張掌姿勢（解鎖、散開、關閉面板的那個張掌不算）。
    /// - 握拳或散開之後不久不會觸發。
    /// - 手掌移動太多（在揮手）就重新計時。
    private mutating func detectPaletteHold(primary: HandObservation?, pStable: HandPosture?, now: TimeInterval, events: inout [HandInteractionEvent]) {
        if let pStable, pStable != .openPalm, now - lastUnlock >= 0.3 { palmHoldArmed = true }
        guard pStable == .openPalm, palmHoldArmed, let primary,
              now - lastFistTime >= configuration.fistToOpenMaximum + 0.6,
              now - lastScatter >= configuration.scatterCooldown,
              now - lastPaletteClose >= configuration.paletteCooldown
        else {
            palmHoldStart = nil
            return
        }
        let palm = primary.palmCenter
        if let start = palmHoldStart {
            if hypot(Double(palm.x - palmHoldAnchor.x), Double(palm.y - palmHoldAnchor.y)) > configuration.paletteHoldMaxDrift {
                palmHoldStart = now
                palmHoldAnchor = palm
            } else if now - start >= configuration.paletteHold {
                palmHoldStart = nil
                palmHoldArmed = false
                mode = .palette
                modalSince = now
                modalArmed = false
                events.append(.openPalette)
            }
        } else {
            palmHoldStart = now
            palmHoldAnchor = palm
        }
    }

    // MARK: 總覽與面板

    /// 總覽與面板：手指向項目，捏合確認，張掌或握拳取消。
    private mutating func updateModal(primary: HandObservation?, pStable: HandPosture?, now: TimeInterval, events: inout [HandInteractionEvent]) {
        let timeout = mode == .overview ? configuration.overviewTimeout : configuration.paletteTimeout
        if now - modalSince > timeout {
            finishModal(.cancel, now: now, events: &events)
            return
        }

        if let primary {
            // 瞄準規則與一般模式相同（劍指，或自由指向）。
            let aiming: Bool
            switch configuration.aimStyle {
            case .sword: aiming = pStable == .point
            case .free: aiming = pStable.map { ![.fist, .openPalm, .threeFingers].contains($0) } ?? false
            }
            if aiming {
                events.append(.aim(configuration.aimStyle == .sword ? primary.pointTip : primary.pinchPoint))
                aimActive = true
            }
        }

        // 手要先離開「開啟時的姿勢」（張掌／握拳），之後的捏合與張掌才算數。
        if let pStable, pStable != .openPalm, pStable != .fist { modalArmed = true }
        guard modalArmed, now - modalSince >= configuration.modalArmDelay, let pStable else { return }

        if pStable == .pinch, previousPrimary != .pinch {
            finishModal(.confirm, now: now, events: &events)
        } else if (pStable == .openPalm || pStable == .fist), previousPrimary != pStable {
            finishModal(.cancel, now: now, events: &events)
        }
    }

    private mutating func finishModal(_ event: HandInteractionEvent, now: TimeInterval, events: inout [HandInteractionEvent]) {
        events.append(event)
        exitModal(now: now)
    }
}

/// 姿勢穩定化：新姿勢要連續維持 `debounce` 才會變成「穩定姿勢」。
/// 手短暫消失（單幀掉偵測）時，穩定姿勢會保留一小段時間，避免重新出現時被當成新的手勢邊緣。
struct PostureDebouncer: Sendable {
    private(set) var stable: HandPosture?
    private var candidate: HandPosture?
    private var candidateSince: TimeInterval = 0
    private var lastSeen: TimeInterval = -.infinity
    /// 消失超過這麼久，穩定姿勢才清除。
    private let clearAfter: TimeInterval = 0.4

    mutating func feed(_ posture: HandPosture?, now: TimeInterval, debounce: TimeInterval) -> HandPosture? {
        guard let posture else {
            candidate = nil
            if stable != nil, now - lastSeen > clearAfter { stable = nil }
            return stable
        }
        lastSeen = now
        if posture == stable {
            candidate = nil
        } else if posture == candidate {
            if now - candidateSince >= debounce {
                stable = posture
                candidate = nil
            }
        } else {
            candidate = posture
            candidateSince = now
            // 第一次看到手時沒有任何穩定姿勢，直接採用，不必等。
            if stable == nil && debounce <= 0 { stable = posture }
        }
        return stable
    }
}
