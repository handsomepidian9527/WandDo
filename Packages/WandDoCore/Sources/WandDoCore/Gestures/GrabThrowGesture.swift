import CoreGraphics
import Foundation

/// ② 抓著拖、鬆手放／甩出。物理直覺的「按住」：
///
/// - 自然握拳或捏合並按住＝抓住光球瞄準的視窗，手移到哪視窗跟到哪。
/// - 張開手＝放下。放開之前帶著明顯速度，由 Mac 以放手前約 100 毫秒的速度判斷：
///   左／右半屏、最大化、最小化，或朝相鄰螢幕拋飛。
/// - 防抖：單幀漏判（姿勢閃一下、手被遮一下）不會掉鎖。真正張開要持續 `openConfirm` 才放開；
///   變成其他姿勢要持續 `glitchGrace` 才放開；手消失則有 `handLostGrace` 的遮蔽寬限。
/// - 純手勢抓取只在徒手模式啟用。持筆模式握筆就像捏合，所以改由 Apple Pencil Squeeze 抓取
///   （`externalGrab`）：這個手勢只負責讓手帶著視窗移動，張掌放開。
public struct GrabThrowGesture: WandGesturePlugin {
    public struct Configuration: Sendable, Equatable {
        /// 瞄準之後，多久之內握拳或捏合才算抓取。
        public var maxAimToGrabGap: TimeInterval = 0.8
        /// 抓取位置往回推多久（握拳動作本身會讓手晃動）。
        public var lookback: TimeInterval = 0.15
        /// 放開之後，這段時間內不會再抓。
        public var cooldown: TimeInterval = 0.15
        /// 手掌張開要持續多久，才算放開。
        public var openConfirm: TimeInterval = 0.06
        /// 變成其他姿勢要持續多久，才算放開。單幀漏判不會掉鎖。
        public var glitchGrace: TimeInterval = 0.15
        /// 手消失多久才放開（遮蔽寬限）。
        public var handLostGrace: TimeInterval = 1.5
        /// 手消失這麼久之後重新出現，要重新對齊拖曳。
        public var reappearGap: TimeInterval = 0.25
        /// 雙手模式下，一隻手握拳後等多久，看另一隻手是不是也要握（那是縮放，不是抓取）。
        public var pairingDelay: TimeInterval = 0.04
        public init() {}
    }

    private enum State: Sendable { case idle, held, external }

    public let id = "grabThrow"
    public let priority = 50
    public var configuration: Configuration

    private var state = State.idle
    private var tracker = AimTracker(entryDwell: 0.04)
    private var previousStable: HandPosture?
    private var lastRelease: TimeInterval = -.infinity
    private var lastSeen: TimeInterval?
    private var openSince: TimeInterval?
    private var nonHoldSince: TimeInterval?
    private var needsReanchor = false
    private var handDriven = true
    private var pendingSince: TimeInterval?
    private var lastEpoch = 0

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    public var hint: String? {
        state == .idle ? nil : "已抓取・張開手放下，快甩可排版"
    }

    public mutating func reset() {
        state = .idle
        tracker.reset()
        previousStable = nil
        lastSeen = nil
        openSince = nil
        nonHoldSince = nil
        pendingSince = nil
        needsReanchor = false
    }

    private mutating func release(_ reason: GrabRelease, now: TimeInterval) -> GestureOutput {
        state = .idle
        lastRelease = now
        openSince = nil
        nonHoldSince = nil
        pendingSince = nil
        tracker.reset()
        return GestureOutput(commands: [.grabEnded(reason)])
    }

    public mutating func update(_ input: GestureInput) -> GestureOutput {
        let now = input.now
        if input.sourceEpoch != lastEpoch {
            lastEpoch = input.sourceEpoch
            tracker.reset()
            pendingSince = nil
            needsReanchor = true
        }
        defer {
            if let primary = input.primary {
                previousStable = primary.stablePosture
                lastSeen = now
            }
        }

        // 總覽或面板開啟：一般手勢暫停。
        if input.mode != .normal {
            if state == .held { return release(.superseded, now: now) }
            if state == .external { state = .idle }
            tracker.reset()
            pendingSince = nil
            return .idle
        }

        // Apple Pencil Squeeze 鎖住了視窗：手帶著視窗移動，張掌放開。
        if input.externalGrab {
            return updateExternal(input)
        } else if state == .external {
            state = .idle
            lastRelease = now
        }

        // 雙手縮放等優先權更高的手勢接手：視窗留在原地。
        if input.isSuppressed {
            pendingSince = nil
            if state == .held { return release(.superseded, now: now) }
            tracker.lose()
            return .idle
        }

        switch state {
        case .idle: return updateIdle(input)
        case .held: return updateHeld(input)
        case .external: return .idle
        }
    }

    // MARK: 一般抓取

    private mutating func updateIdle(_ input: GestureInput) -> GestureOutput {
        let now = input.now
        guard !input.penMode, !input.isUncertain, let hand = input.primary else {
            tracker.lose()
            pendingSince = nil
            return .idle
        }
        if AimGesture.isAimPosture(hand.stablePosture, penMode: false) {
            _ = tracker.feed(point: hand.aimPoint(penMode: false), now: now)
            pendingSince = nil
            return .idle
        }
        tracker.lose()
        guard hand.isGrabbing else {
            pendingSince = nil
            return .idle
        }
        // 雙手模式下，另一隻手也握著：那是雙手手勢（縮放）的範圍，不是抓取。
        if input.twoHandEnabled, input.secondary?.isGrabbing == true {
            pendingSince = nil
            return .idle
        }
        if let since = pendingSince {
            // 雙手模式下等另一隻手：等夠了仍然只有這一隻在握，就是抓取。
            guard now - since >= configuration.pairingDelay else { return .idle }
            return beginGrab(input, edgeTime: since)
        }
        // 抓取的邊緣：剛從瞄準變成握拳或捏合。
        guard previousStable != hand.stablePosture,
              let lastAim = tracker.lastAimTime, now - lastAim <= configuration.maxAimToGrabGap,
              now - lastRelease >= configuration.cooldown, now >= input.quietUntil
        else { return .idle }
        if input.twoHandEnabled, input.secondary != nil {
            pendingSince = now
            return .idle
        }
        return beginGrab(input, edgeTime: now)
    }

    private mutating func beginGrab(_ input: GestureInput, edgeTime: TimeInterval) -> GestureOutput {
        pendingSince = nil
        guard let point = tracker.point(before: edgeTime, lookback: configuration.lookback) else { return .idle }
        state = .held
        handDriven = true
        needsReanchor = true
        openSince = nil
        nonHoldSince = nil
        return GestureOutput(commands: [.grabBegan(at: point)], engaged: true)
    }

    private mutating func updateHeld(_ input: GestureInput) -> GestureOutput {
        let now = input.now
        guard let hand = input.primary else {
            // 手被遮蔽或移出畫面：寬限期內絕不放開。
            let absent = now - (lastSeen ?? now)
            if absent > configuration.handLostGrace { return release(.handLost, now: now) }
            return GestureOutput(engaged: true)
        }
        var commands: [WandCommand] = []
        if let seen = lastSeen, now - seen > configuration.reappearGap { needsReanchor = true }

        if hand.stablePosture == .openPalm {
            nonHoldSince = nil
            if openSince == nil { openSince = now }
            if let since = openSince, now - since >= configuration.openConfirm {
                return release(.released(openedAt: since), now: now)
            }
            return GestureOutput(engaged: true)      // 張手過程中視窗凍結，不會被張手的動作帶走
        }
        openSince = nil
        if hand.isGrabbing {
            nonHoldSince = nil
            let point = hand.palm
            if needsReanchor {
                needsReanchor = false
                commands.append(.grabReanchor(point))
            }
            commands.append(.grabMoved(point))
            return GestureOutput(commands: commands, engaged: true)
        }
        // 其他姿勢：可能只是單幀漏判。先凍結，撐過防抖緩衝才放開。
        if nonHoldSince == nil { nonHoldSince = now }
        if let since = nonHoldSince, now - since >= configuration.glitchGrace, !input.isUncertain {
            return release(.postureLost, now: now)
        }
        return GestureOutput(engaged: true)
    }

    // MARK: Apple Pencil Squeeze 鎖住的視窗

    private mutating func updateExternal(_ input: GestureInput) -> GestureOutput {
        let now = input.now
        if state != .external {
            state = .external
            // 鎖定當下手還在畫面中，才算「手驅動」；否則不會因為沒有手而自動放開。
            handDriven = lastSeen.map { now - $0 < 0.6 } ?? false
            needsReanchor = true
            openSince = nil
        }
        guard let hand = input.primary else {
            if handDriven, now - (lastSeen ?? now) > configuration.handLostGrace { return release(.handLost, now: now) }
            return GestureOutput(engaged: true)
        }
        var commands: [WandCommand] = []
        if let seen = lastSeen, now - seen > configuration.reappearGap { needsReanchor = true }
        if hand.stablePosture == .openPalm {
            if openSince == nil { openSince = now }
            if let since = openSince, now - since >= configuration.openConfirm {
                return release(.released(openedAt: since), now: now)
            }
            return GestureOutput(engaged: true)
        }
        openSince = nil
        let point = hand.aimPoint(penMode: input.penMode)
        if needsReanchor {
            needsReanchor = false
            commands.append(.grabReanchor(point))
        }
        commands.append(.grabMoved(point))
        return GestureOutput(commands: commands, engaged: true)
    }
}
