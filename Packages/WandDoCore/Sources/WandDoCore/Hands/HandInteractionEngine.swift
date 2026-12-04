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
    /// 第一隻手捏合後，等第二隻手多久。第二隻手也捏合就是縮放，否則視為解鎖。
    public var pairWindow: TimeInterval = 0.25
    /// 兩手張掌向外推：距離至少要增加這麼多，且在這段時間內。
    public var twoHandScatterGrowth = 0.25
    public var twoHandScatterWindow: TimeInterval = 0.5
    /// 縮放結束後，這段時間內的捏合不當成解鎖。
    public var postResizeQuiet: TimeInterval = 0.6
    /// 手被遮蔽後重新出現，這段時間內的捏合不當成解鎖（手還捏著，只是重新被偵測到）。
    public var reappearQuiet: TimeInterval = 0.5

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
        let primary = selection.primary
        let secondary = configuration.twoHandEnabled ? selection.secondary : nil

        let pStable = primaryPosture.feed(primary?.posture, now: now, debounce: configuration.postureDebounce)
        let sStable = secondaryPosture.feed(secondary?.posture, now: now, debounce: configuration.postureDebounce)
        let gapBefore = lastPrimarySeen.map { now - $0 }
        if primary != nil { lastPrimarySeen = now }

        if isLocked {
            updateLocked(primary: primary, secondary: secondary, pStable: pStable, sStable: sStable, gapBefore: gapBefore, now: now, events: &events)
        } else {
            updateUnlocked(primary: primary, secondary: secondary, pStable: pStable, sStable: sStable, now: now, events: &events)
        }

        previousPrimary = pStable
        previousPinchCount = pinchCount(pStable, sStable)
        return events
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
            }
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

        // 縮放進行中
        if isResizing {
            let count = pinchCount(pStable, sStable)
            if count < 2 || secondary == nil {
                isResizing = false
                lastResizeEnd = now
                needsReanchor = true
                events.append(.resizeEnded)
            } else {
                let scale = TwoHandResize.scale(
                    startDistance: resizeStartDistance, a: primary.pinchPoint, b: secondary!.pinchPoint,
                    aspectRatio: configuration.aspectRatio)
                events.append(.resize(scale: scale))
            }
            return
        }

        // 捏合邊緣：再次捏合解鎖；雙手模式下先等一下，看第二隻手是不是也要捏（縮放）。
        let count = pinchCount(pStable, sStable)
        let pinchEdge = count > previousPinchCount
        let quiet = now - lockedAt >= configuration.lockCooldown
            && now - lastResizeEnd >= configuration.postResizeQuiet
            && now >= suppressPinchUntil

        if pinchEdge && quiet {
            if configuration.twoHandEnabled {
                if count >= 2, startResize(primary: primary, secondary: secondary, now: now, events: &events) { return }
                if pinchGesturesEnabled, pendingUnlockSince == nil { pendingUnlockSince = now }
            } else if pinchGesturesEnabled {
                unlock(.pinch, now: now, events: &events)
                return
            }
        } else if let since = pendingUnlockSince {
            if count >= 2, startResize(primary: primary, secondary: secondary, now: now, events: &events) {
                pendingUnlockSince = nil
                return
            }
            if now - since >= configuration.pairWindow {
                pendingUnlockSince = nil
                unlock(.pinch, now: now, events: &events)
                return
            }
        }

        // 等待第二隻手期間，手正在動作，先不要拖曳視窗。
        if pendingUnlockSince != nil { return }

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
        isResizing = true
        pendingUnlockSince = nil
        events.append(.resizeBegan)
        return true
    }

    private mutating func unlock(_ reason: HandUnlockReason, now: TimeInterval, events: inout [HandInteractionEvent]) {
        if isResizing { events.append(.resizeEnded) }
        resetLockState()
        lastUnlock = now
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
        } else if aimActive, let seen = lastPrimarySeen, now - seen > configuration.aimLostDelay {
            aimActive = false
            events.append(.aimLost)
        }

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
        }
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
