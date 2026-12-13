import AppKit
import Foundation
import Observation
import WandDoCore

/// 手勢輸入的總指揮：
///
/// ```
/// Mac 鏡頭 ┐                                                       ┌─ 光球（自然舉手瞄準）
///          ├─ 忽略區 ─ 選手 ─ 雙鏡頭融合 ─ 手勢外掛（黃金 4 式）─┼─ 抓著拖、鬆手放／甩出
/// iPad 鏡頭 ┘   (各自一份選手狀態)         ↑ 人臉防護可暫停        ├─ 雙手拉合縮放、外撥散開
///                                                                 └─ 單掌橫拂
/// ```
///
/// 所有判斷都在 `WandDoCore` 的純邏輯裡；這裡只負責把標準化的 `WandCommand` 換成座標並呼叫視窗引擎與系統動作。
@MainActor
@Observable
final class HandCoordinator {
    // MARK: 設定（由 AppModel 同步）

    var mode: HandMode = .autoSingle {
        didSet {
            macSelector.mode = mode
            padSelector.mode = mode
            gestures.configuration.twoHandEnabled = mode == .twoHand
            fusion.configuration.preferTwoHands = mode == .twoHand
        }
    }
    var aimStyle: AimStyle = .sword {
        didSet { gestures.configuration.aimStyle = aimStyle }
    }
    var invertChirality = false {
        didSet {
            macSelector.invertChirality = invertChirality
            padSelector.invertChirality = invertChirality
        }
    }
    var region = ActiveTrackingRegion.default
    /// 手的移動範圍（佔有效範圍的比例）。
    var reach = 0.8
    /// 平滑度 0...1。
    var smoothing = 0.55 {
        didSet { filter.minCutoff = 3.0 - 2.5 * min(max(smoothing, 0), 1) }
    }

    /// 辨識信心低於這個值，就當作「看不清楚」：暫停所有動作，只保留預覽。
    var minimumConfidence: Float = 0.35 {
        didSet { gestures.configuration.minimumConfidence = minimumConfidence }
    }

    /// 單掌橫拂要做什麼。
    var palmSwipeAction: PalmSwipeAction = .switchSpace

    /// 人臉防護（沒人、多人、轉太側、非本人）暫停了手勢。
    private(set) var pausedReason: FaceGuardReason?

    // MARK: 狀態（給主控台顯示）

    /// 目前信心不足、動作已暫停。
    private(set) var isUncertain = false
    /// 目前的介面模式（總覽或浮動面板開啟時為非 normal）。
    private(set) var uiMode: HandUIMode = .normal

    /// 目前負責驅動光球的鏡頭。
    private(set) var activeSource: CameraSource?
    /// 目前追蹤的那隻手。
    private(set) var trackedHand: HandObservation?
    private(set) var isLockedByHand = false
    /// iPad 鏡頭協作是否正在送資料。
    private(set) var padCameraActive = false
    /// 手勢引擎的一行提示（例如「雙手就緒・兩手都握拳或捏合，拉開或合攏」）。
    private(set) var gestureHint: String?
    /// 每個鏡頭「看到幾隻、用了幾隻、為什麼沒用」。約每 0.2 秒更新一次（給主控台，不必每幀重畫）。
    private(set) var macReport = HandTrackingReport.empty
    private(set) var padReport = HandTrackingReport.empty

    @ObservationIgnored var boundsForSource: (CameraSource?) -> CGRect = { _ in .zero }
    private func boundsProvider() -> CGRect { boundsForSource(activeSource) }
    @ObservationIgnored private var horizontalPair: DualCameraFusion.HorizontalPair?
    @ObservationIgnored private var handoff: CameraPointMapper.Handoff?
    @ObservationIgnored private var handoffPointer: CGPoint?
    @ObservationIgnored var onEvent: ((String) -> Void)?

    // MARK: 內部

    @ObservationIgnored private let engine: WandDoEngine
    @ObservationIgnored private var macSelector = HandSelector()
    @ObservationIgnored private var padSelector = HandSelector()
    @ObservationIgnored private var fusion = DualCameraFusion()
    @ObservationIgnored private var gestures: GestureEngine
    /// 目前的抓取是不是手勢自己發起的（相對於 Apple Pencil Squeeze 或 iPad）。
    @ObservationIgnored private var handGrabActive = false
    @ObservationIgnored private var filter = OneEuroFilter2D(minCutoff: 1.75, beta: 24)
    @ObservationIgnored private var macReading: DualCameraFusion.Reading?
    @ObservationIgnored private var padReading: DualCameraFusion.Reading?
    @ObservationIgnored private var lastSource: CameraSource?
    @ObservationIgnored private var lastBounds: CGRect?
    @ObservationIgnored private var lastSample: TimeInterval?
    @ObservationIgnored private var grabChirality: Chirality?
    @ObservationIgnored private var swipeTargetID: WindowID?
    @ObservationIgnored private var padFace: FaceSummary?
    var recentPadFace: FaceSummary? {
        ProcessInfo.processInfo.systemUptime - lastPadFrame <= fusion.configuration.staleTimeout ? padFace : nil
    }
    @ObservationIgnored private var lastIngest: TimeInterval = 0
    @ObservationIgnored private var lastPadFrame: TimeInterval = -.infinity
    @ObservationIgnored private var tick: Timer?
    @ObservationIgnored private var pointerStabilizer = PointerStabilizer()
    @ObservationIgnored private var targetStabilizer = TargetStabilizer()
    @ObservationIgnored private var paletteSelector = PaletteSelector()
    @ObservationIgnored private var paletteLayout: PaletteLayout?
    @ObservationIgnored private var paletteTarget: WindowInfo?
    /// 總覽或面板中最近的指標位置，用來決定「捏合」確認的位置（取捏合前一小段時間的位置，避免捏合動作把游標帶歪）。
    @ObservationIgnored private var modalHistory: [(time: TimeInterval, point: CGPoint)] = []
    @ObservationIgnored private var lastReportPublish: TimeInterval = 0

    /// 鏡頭影像的寬高比。Mac 鏡頭以 640×480 擷取。
    private static let cameraAspect = 4.0 / 3.0

    init(engine: WandDoEngine) {
        self.engine = engine
        var gestureConfiguration = GestureEngineConfiguration()
        gestureConfiguration.aspectRatio = Self.cameraAspect
        gestures = GestureEngine(configuration: gestureConfiguration)
        smoothing = 0.55
        engine.modalConfirm = { [weak self] in self?.confirmFromPencil() ?? false }
    }

    func start() {
        guard tick == nil else { return }
        // 沒有新資料進來時（手被遮蔽、iPad 鏡頭斷線），仍要讓遮蔽寬限與逾時繼續計時。
        tick = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.idleTick() }
        }
    }

    func stop() {
        tick?.invalidate()
        tick = nil
    }

    // MARK: 輸入

    func ingestLocal(_ frame: HandFrame, faceBoxes: [CGRect] = []) {
        guard pausedReason == nil else { macReading = nil; return }
        let filter = FaceOverlapIgnore()
        var usable = frame
        usable.hands.removeAll { filter.ignores($0, faces: faceBoxes) }
        macReading = reading(from: usable, source: .mac, selector: &macSelector)
        process()
    }

    func ingestRemote(_ frame: HandFrame) {
        let now = ProcessInfo.processInfo.systemUptime
        if frame == .empty { clearRemote(); process(); return }
        padFace = frame.face
        lastPadFrame = now
        if !padCameraActive { padCameraActive = true }
        guard pausedReason == nil else { padReading = nil; return }
        padReading = reading(from: frame, source: .pad, selector: &padSelector)
        process()
    }

    /// 鏡頭被關閉或 iPad 離線：清掉該端的資料。
    func clearLocal() { macReading = nil; macSelector.resetSticky(); macReport = .empty }
    func clearRemote() { padFace = nil; padReading = nil; padSelector.resetSticky(); padCameraActive = false; padReport = .empty }

    private func reading(from frame: HandFrame, source: CameraSource, selector: inout HandSelector) -> DualCameraFusion.Reading {
        let now = ProcessInfo.processInfo.systemUptime
        let grabbing = gestures.isGrabbing || isLockedByHand
        let locked = grabbing || gestures.isExpanding
        let isActive = activeSource == nil || activeSource == source
        // 只鎖定目前主控鏡頭的角色；待機鏡頭不鎖死舊手，並在抓取期間對齊主手的左右手身分，避免跨屏接錯手。
        selector.rolesLocked = locked && isActive
        selector.preferredChirality = (grabbing && activeSource != nil && activeSource != source) ? grabChirality : nil
        // 忽略區在選手時一起判斷，被排除的手會留下原因，而不是當作沒看到。
        return DualCameraFusion.Reading(selection: selector.select(frame.hands, region: region, now: now), time: now,
                                        face: frame.face, aspectRatio: frame.aspectRatio)
    }

    private func publishReports(now: TimeInterval) {
        guard now - lastReportPublish >= 0.2 else { return }
        lastReportPublish = now
        let mac = macReading.map { _ in macSelector.report } ?? .empty
        let pad = padReading.map { _ in padSelector.report } ?? .empty
        if mac != macReport { macReport = mac }
        if pad != padReport { padReport = pad }
    }

    // MARK: 鎖定狀態同步

    /// 視窗引擎的鎖定狀態改變（Squeeze 鎖定、快揮後自動解鎖、鎖定失敗）。
    func noteLock(_ state: LockState) {
        let now = ProcessInfo.processInfo.systemUptime
        if state.isLocked {
            // 手勢自己發起的抓取，手勢外掛本來就知道；只有 Apple Pencil Squeeze 或 iPad 發起的才是「外部抓取」。
            if !handGrabActive { gestures.noteExternalGrab(true, now: now) }
        } else {
            // 視窗引擎放開了：可能是抓取失敗，或 iPad 送來的快揮。手勢這邊也回到沒抓取的狀態。
            if handGrabActive {
                handGrabActive = false
                gestures.abortGrab(now: now)
            }
            gestures.noteExternalGrab(false, now: now)
        }
        isLockedByHand = state.isLocked
        if !state.isLocked { filter.reset(); pointerStabilizer.reset(); handoff = nil; handoffPointer = nil }
    }

    /// 人臉防護的結果。暫停時立刻放開正在抓的視窗、清掉手勢狀態，並把光球收起來。
    func setFaceGuardPause(_ reason: FaceGuardReason?) {
        guard reason != pausedReason else { return }
        let wasPaused = pausedReason != nil
        pausedReason = reason
        guard reason != nil, !wasPaused else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if gestures.isExpanding { engine.endExpand(commit: nil) }
        if handGrabActive || engine.grabbed != nil { handGrabActive = false; engine.endGrab() }
        gestures.reset()
        handoff = nil
        handoffPointer = nil
        gestures.abortGrab(now: now)
        closeModalUI()
        macReading = nil
        padReading = nil
        macSelector.resetSticky()
        padSelector.resetSticky()
        filter.reset()
        pointerStabilizer.reset()
        targetStabilizer.reset()
        engine.overlay.showHandMarkers([])
        engine.overlay.showChip(nil, near: nil)
        engine.overlay.hideImmediately()
        onEvent?(reason.map { $0.text } ?? "")
    }

    private func closeModalUI() {
        if uiMode == .overview { SystemActions.pressEscape() }
        uiMode = .normal
        closePalette()
    }

    /// 從主控台叫出浮動面板（手勢本身不再提供叫出面板的動作）。
    func openPaletteFromUI() {
        let now = ProcessInfo.processInfo.systemUptime
        gestures.enter(.palette, now: now)
        guard gestures.mode == .palette else { return }
        openPalette(now: now)
    }

    /// Apple Pencil 的 Squeeze：面板或總覽開啟時當作「確認」。回傳 true 代表已處理。
    func confirmFromPencil() -> Bool {
        guard uiMode != .normal else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        gestures.exitModal(now: now)
        confirm(now: now)
        return true
    }

    // MARK: 處理

    private func idleTick() {
        let now = ProcessInfo.processInfo.systemUptime
        if padCameraActive, now - lastPadFrame > 1.5 { clearRemote() }
        guard now - lastIngest > 0.08 else { return }   // 有資料進來時由 ingest 驅動
        process()
    }

    private func process() {
        let now = ProcessInfo.processInfo.systemUptime
        lastIngest = now
        horizontalPair = padCameraActive ? DualCameraFusion.HorizontalPair(
            mac: boundsForSource(.mac), pad: boundsForSource(.pad),
            region: region.mappingRegion(reach: reach), minimum: minimumConfidence) : nil
        let orbPoint = engine.grabbed.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? engine.lastPointer
        let orbSource: CameraSource? = orbPoint.flatMap { p in
            if padCameraActive && boundsForSource(.pad).contains(p) { return .pad }
            if boundsForSource(.mac).contains(p) { return .mac }
            return nil
        }
        let fused = fusion.update(mac: macReading, pad: padReading, now: now,
                                  horizontalPair: horizontalPair, dragging: gestures.isGrabbing || isLockedByHand,
                                  orbSource: orbSource, deferSwitch: gestures.isSwiping)
        if activeSource != fused.source { activeSource = fused.source }
        if let source = fused.source, let sample = source == .pad ? padReading : macReading {
            let bounds = boundsProvider()
            let aspect = sample.aspectRatio.flatMap { (0.25...4).contains($0) ? $0 : nil } ?? Self.cameraAspect
            // 即使中間有空幀也要重新對齊。避免把另一部相機的座標當成拖曳或快揮。
            if lastSource != source || lastBounds != bounds || gestures.configuration.aspectRatio != aspect {
                if lastSource != nil { gestures.noteSourceChanged() }
                handoff = nil
                handoffPointer = lastSource != nil && (horizontalPair != nil || isLockedByHand) ? engine.lastPointer : nil
                lastSource = source
                lastBounds = bounds
                gestures.configuration.aspectRatio = aspect
                filter.reset()
                pointerStabilizer.reset()
                targetStabilizer.reset()
                modalHistory.removeAll()
            } else if lastSample == sample.time {
                // 副鏡頭更新或計時器觸發，不可把同一筆主鏡頭資料重複當成新姿勢。
                publishReports(now: now)
                return
            }
            lastSample = sample.time
        } else {
            lastSample = nil
        }
        if trackedHand != fused.selection.primary { trackedHand = fused.selection.primary }
        if gestures.isGrabbing || isLockedByHand {
            if let chirality = fused.selection.primary?.chirality { grabChirality = chirality }
        } else {
            grabChirality = nil
        }

        for command in gestures.update(fused.selection, now: now) {
            handle(command, fused: fused.selection, now: now)
        }
        if gestures.isPalmArmed {
            if swipeTargetID == nil { swipeTargetID = engine.currentTarget?.id }
        } else {
            swipeTargetID = nil
        }
        if gestureHint != gestures.hint {
            gestureHint = gestures.hint
            if (mode == .twoHand && (gestures.isGrabbing || gestures.isExpanding)) || gestureHint != nil {
                refreshChip()
            } else if gestureHint == nil && !gestures.isGrabbing && !gestures.isExpanding {
                refreshChip()
            }
        }
        updateHandMarkers(fused.selection)
        publishReports(now: now)
    }

    // MARK: 雙手標記

    /// 雙手模式：在畫面上分別標出兩隻手的位置與狀態。只用關鍵點，不顯示鏡頭影像。
    private func updateHandMarkers(_ selection: HandSelection) {
        guard mode == .twoHand else {
            engine.overlay.showHandMarkers([])
            return
        }
        guard let activeSource else { engine.overlay.showHandMarkers([]); return }
        let report = activeSource == .pad ? padSelector.report : macSelector.report
        let mapping = region.mappingRegion(reach: reach)
        let bounds = boundsProvider()
        let minimum = minimumConfidence
        var markers: [MagicOrbOverlayController.HandMarker] = []
        for entry in report.hands {
            // 被排除的手只在抓取中（正在做雙手操作）才標出來，平常不打擾。
            if entry.role == nil && !(gestures.isGrabbing || gestures.isExpanding) { continue }
            let hand = entry.hand
            let anchor = hand.palmCenter
            let point = clamp(CameraPointMapper.quartzPoint(normalized: CameraPointMapper.screenPoint(userView: anchor, region: mapping), in: bounds))
            let side = Self.sideName(entry.chirality)
            let text: String
            let style: MagicOrbOverlayController.HandMarker.Style
            if let exclusion = entry.exclusion {
                text = "\(side)・未使用：\(exclusion.text)"
                style = .ignored
            } else if hand.confidence < minimum || !hand.keyJointsClear(minimum: minimum) {
                text = "\(side)・暫時看不清楚"
                style = .unclear
            } else {
                let posture = entry.role == .primary ? gestures.primaryStablePosture : gestures.secondaryStablePosture
                let role: String = switch (entry.role, gestures.isGrabbing, gestures.isExpanding) {
                case (_, _, true): "縮放"
                case (.primary, true, _): "拖曳"
                case (.secondary, true, _): "待命"
                case (.primary, false, _): "瞄準"
                case (.secondary, false, _): "準備加入縮放"
                default: "待命"
                }
                text = "\(side)・\(role)・\(Self.postureName(posture ?? hand.posture))"
                style = entry.role == .primary ? .primary : .secondary
            }
            markers.append(.init(point: point, text: text, style: style))
        }
        engine.overlay.showHandMarkers(markers)
    }

    static func sideName(_ chirality: Chirality?) -> String {
        switch chirality {
        case .left: "左手"
        case .right: "右手"
        case nil: "左右待確認"
        }
    }

    private func handle(_ command: WandCommand, fused: HandSelection, now: TimeInterval) {
        switch command {
        case .aim(let point):
            let position = quartz(point, now: now, smoothed: true)
            switch uiMode {
            case .overview: moveOverviewPointer(to: position, now: now)
            case .palette: movePalettePointer(to: position, now: now)
            case .normal:
                let windows = engine.scanner.windows(maxAge: 0.1)
                let stable = targetStabilizer.update(pointer: position, windows: windows, now: now)
                engine.hover(at: position, source: .local, previewWindowID: stable)
            }
            refreshChip()

        case .aimLost:
            handoff = nil
            handoffPointer = nil
            filter.reset()
            pointerStabilizer.reset()
            targetStabilizer.reset()
            engine.overlay.showChip(nil, near: nil)
            if let last = engine.lastPointer { engine.hover(at: last, ended: true) }

        case .grabBegan(let point):
            // 抓取位置不經過濾波：它本來就是握拳之前的穩定位置。
            // 抓的是使用者剛才看到被高亮的那個視窗（穩定目標），不是握拳瞬間游標剛好蓋到的視窗。
            let position = quartz(point, now: now, smoothed: false)
            handoff = nil
            handGrabActive = true
            engine.beginGrab(at: position, windowID: targetStabilizer.currentID, flickOnRelease: true)

        case .grabReanchor(let point):
            if horizontalPair != nil || handoff != nil {
                handoffPointer = engine.lastPointer
                filter.reset()
                pointerStabilizer.reset()
            }
            engine.reanchorDrag(at: quartz(point, now: now, smoothed: true))

        case .grabMoved(let point):
            engine.hover(at: quartz(point, now: now, smoothed: true), source: .local)
            refreshChip()

        case .grabEnded(let reason):
            handoff = nil
            handoffPointer = nil
            handGrabActive = false
            targetStabilizer.reset()
            switch reason {
            case .released(let openedAt):
                engine.endGrab(releasedAt: openedAt)
                onEvent?("張開手：放下")
            case .postureLost:
                engine.endGrab()
                onEvent?("手勢中斷：放下")
            case .handLost:
                engine.endGrab()
                onEvent?("手離開畫面超過 1.5 秒：自動放下")
            case .superseded:
                engine.endGrab()
            }
            engine.overlay.showChip("已放開", near: engine.lastPointer)

        case .expandBegan:
            // 雙手接手：先放開單手抓著的視窗，再縮放同一個視窗。
            if handGrabActive || engine.grabbed != nil { handGrabActive = false; engine.endGrab() }
            if let a = fused.primary, let b = fused.secondary {
                let mid = CGPoint(x: (a.palmCenter.x + b.palmCenter.x) / 2, y: (a.palmCenter.y + b.palmCenter.y) / 2)
                let screen = clamp(CameraPointMapper.quartzPoint(
                    normalized: CameraPointMapper.screenPoint(userView: mid, region: region.mappingRegion(reach: reach)),
                    in: boundsProvider()))
                let bounds = boundsProvider()
                let display = engine.displayMonitor.displays.first { $0.bounds == bounds }
                engine.beginExpand(near: screen, displayID: display?.id)
            } else {
                engine.beginExpand(near: nil)
            }

        case .expandScale(let scale):
            engine.updateExpand(scale: scale)
            refreshChip()

        case .expandEnded(_, let commit):
            engine.endExpand(commit: commit)
            engine.overlay.showChip(commit == .maximize ? "已最大化" : (commit == .minimize ? "已最小化" : "縮放完成"), near: engine.lastPointer)

        case .missionControl:
            uiMode = .overview
            modalHistory.removeAll()
            SystemActions.missionControl()
            onEvent?("視窗總覽：指向視窗並握拳或捏合選取，快速橫拂取消")

        case .palmSwipe(let direction):
            performPalmSwipe(direction)

        case .uncertain(let uncertain):
            isUncertain = uncertain
            if uncertain {
                engine.overlay.showChip("看不清楚，已暫停動作", near: engine.lastPointer)
            } else {
                refreshChip()
            }

        case .confirm:
            confirm(now: now)

        case .cancel:
            cancel()
        }
    }

    /// 單掌橫拂：切換桌面，或把目前視窗掃向相鄰螢幕（設定可選）。
    private func performPalmSwipe(_ direction: HorizontalDirection) {
        let savedID = swipeTargetID
        swipeTargetID = nil
        switch palmSwipeAction {
        case .switchSpace:
            if SystemActions.switchSpace(direction) {
                engine.overlay.showChip(direction == .left ? "← 切換桌面" : "→ 切換桌面", near: engine.lastPointer)
                onEvent?(direction == .left ? "偵測到單掌左拂：已送出 Control＋左方向鍵切換桌面" : "偵測到單掌右拂：已送出 Control＋右方向鍵切換桌面")
            } else {
                onEvent?("需要「輔助使用」權限才能切換桌面")
            }
        case .sweepWindow:
            let displays = engine.displayMonitor.displays
            let savedWindow = savedID.flatMap { id in engine.scanner.windows(maxAge: 0.2).first { $0.id == id } }
            guard let target = savedWindow ?? engine.currentTarget,
                  let here = QuartzGeometry.display(mostlyContaining: target.frame, in: displays)
            else {
                onEvent?("沒有可以掃走的視窗：先把手舉起來瞄準一個視窗")
                return
            }
            let neighbors = QuartzGeometry.neighborDisplays(of: here.id, in: displays)
            guard let id = neighbors[direction == .left ? .left : .right] else {
                onEvent?(direction == .left ? "左邊沒有螢幕" : "右邊沒有螢幕")
                return
            }
            engine.overlay.showChip(direction == .left ? "← 送往左側螢幕" : "→ 送往右側螢幕", near: engine.lastPointer)
            onEvent?(direction == .left ? "偵測到單掌左拂：正在將視窗掃向左側螢幕" : "偵測到單掌右拂：正在將視窗掃向右側螢幕")
            Task { await engine.perform(.cast(toDisplay: id), windowID: target.id) }
        }
    }

    // MARK: 總覽挑選

    /// 總覽中，用系統游標驅動 Mission Control：它會原生高亮游標下的視窗。
    private func moveOverviewPointer(to position: CGPoint, now: TimeInterval) {
        SystemActions.moveCursor(to: position)
        engine.overlay.show(orbAt: position, highlight: nil, grabbed: false)
        recordModalPoint(position, now: now)
    }

    private func recordModalPoint(_ point: CGPoint, now: TimeInterval) {
        modalHistory.append((now, point))
        modalHistory.removeAll { now - $0.time > 1 }
    }

    /// 捏合之前約 0.2 秒的位置。
    private func pointBeforePinch(now: TimeInterval) -> CGPoint? {
        modalHistory.last { now - $0.time >= 0.2 }?.point ?? modalHistory.first?.point
    }

    // MARK: 浮動面板

    private func openPalette(now: TimeInterval) {
        let displays = engine.displayMonitor.displays
        let anchor = engine.lastPointer
            ?? displays.first(where: \.isPrimary).map { CGPoint(x: $0.bounds.midX, y: $0.bounds.midY) }
            ?? .zero
        let display = QuartzGeometry.display(containing: anchor, in: displays) ?? QuartzGeometry.nearestDisplay(to: anchor, in: displays)
        guard let display else { gestures.exitModal(now: now); uiMode = .normal; return }

        let target = engine.currentTarget
        paletteTarget = target
        let isSafari = target.map { SafariTabService.isSafari(pid: $0.pid) } ?? false
        let sameAppWindows = target.map { t in engine.scanner.windows(maxAge: 0.5).filter { $0.pid == t.pid }.count } ?? 0
        let items = PaletteItems.make(
            hasTargetWindow: target != nil,
            hasOtherDisplay: displays.count > 1,
            targetIsSafari: isSafari && SafariTabService.automationState() != .denied,
            otherSafariWindowExists: sameAppWindows > 1)
        let layout = PaletteLayout.place(items: items, near: CGPoint(x: display.bounds.midX, y: display.bounds.midY), in: display.visibleBounds)
        paletteLayout = layout
        paletteSelector.reset()
        modalHistory.removeAll()
        uiMode = .palette
        engine.overlay.showPalette(layout: layout, highlighted: nil)
        engine.overlay.showChip("指向項目，握拳或捏合確認", near: CGPoint(x: layout.frame.midX, y: layout.frame.maxY))
        onEvent?("浮動面板：指向項目並握拳或捏合確認，快速橫拂取消")
    }

    private func movePalettePointer(to position: CGPoint, now: TimeInterval) {
        guard let layout = paletteLayout else { return }
        let index = paletteSelector.update(pointer: position, layout: layout, now: now)
        engine.overlay.show(orbAt: position, highlight: nil, grabbed: false)
        engine.overlay.showPalette(layout: layout, highlighted: index)
        recordModalPoint(position, now: now)
    }

    private func closePalette() {
        paletteLayout = nil
        paletteTarget = nil
        paletteSelector.reset()
        engine.overlay.showPalette(layout: nil, highlighted: nil)
        engine.overlay.showChip(nil, near: nil)
    }

    private func confirm(now: TimeInterval) {
        let mode = uiMode
        uiMode = .normal
        switch mode {
        case .overview:
            if let point = pointBeforePinch(now: now) ?? engine.lastPointer {
                SystemActions.click(at: point)
                onEvent?("總覽：選取視窗")
            } else {
                SystemActions.pressEscape()
            }
            modalHistory.removeAll()
        case .palette:
            let item = paletteSelector.highlighted.flatMap { index in paletteLayout.flatMap { $0.items.indices.contains(index) ? $0.items[index] : nil } }
            let target = paletteTarget
            closePalette()
            guard let item else { onEvent?("面板：沒有指到項目，已關閉"); return }
            run(item.action, target: target, now: now)
        case .normal:
            break
        }
    }

    private func cancel() {
        let mode = uiMode
        uiMode = .normal
        switch mode {
        case .overview:
            SystemActions.pressEscape()
            modalHistory.removeAll()
            onEvent?("總覽已取消")
        case .palette:
            closePalette()
            onEvent?("面板已關閉")
        case .normal:
            break
        }
    }

    private func run(_ action: PaletteAction, target: WindowInfo?, now: TimeInterval) {
        switch action {
        case .window(let windowAction):
            Task { await engine.perform(windowAction, windowID: target?.id) }
        case .sendToOtherDisplay:
            guard let id = engine.defaultCastTarget(for: target) else { onEvent?("沒有另一個螢幕可以送過去"); return }
            Task { await engine.perform(.cast(toDisplay: id), windowID: target?.id) }
        case .overview:
            gestures.enter(.overview, now: now)
            uiMode = .overview
            modalHistory.removeAll()
            SystemActions.missionControl()
            onEvent?("視窗總覽：指向視窗並握拳或捏合選取，快速橫拂取消")
        case .space(let direction):
            SystemActions.switchSpace(direction)
        case .tabToNewWindow, .tabToOtherWindow:
            guard let target else { return }
            performTabAction(action, target: target)
        case .close:
            break
        }
    }

    /// Safari 分頁：「新視窗」放到另一個螢幕（只有一個螢幕時偏移一點），「另一個視窗」放進同一個 App 的其他視窗。
    private func performTabAction(_ action: PaletteAction, target: WindowInfo) {
        do {
            let (source, all) = try SafariTabService.match(target)
            let displays = engine.displayMonitor.displays
            let plan: TabDropPlan
            switch action {
            case .tabToOtherWindow:
                guard let other = all.first(where: { $0.id != source.id }) else {
                    onEvent?("沒有另一個 Safari 視窗可以放")
                    return
                }
                plan = source.tabCount >= 2 ? .moveInto(windowID: other.id) : .cancel(reason: "只有一個分頁，請直接拖曳視窗")
            default:
                let here = QuartzGeometry.display(mostlyContaining: target.frame, in: displays)
                let other = displays.first { $0.id != here?.id }
                let drop = other.map { CGPoint(x: $0.visibleBounds.midX, y: $0.visibleBounds.midY) }
                    ?? CGPoint(x: target.frame.midX + 60, y: target.frame.midY + 60)
                // 放到沒有被其他 Safari 視窗標題列涵蓋的位置，確保是「拆成新視窗」。
                plan = TabDropPlanner.plan(sourceWindowID: source.id, drop: drop, windows: [source], displays: displays)
            }
            onEvent?(try SafariTabService.perform(plan, source: source))
        } catch let failure as SafariTabService.Failure {
            onEvent?(failure.message)
        } catch {
            onEvent?("Safari 分頁操作失敗：\(error.localizedDescription)")
        }
    }

    // MARK: 狀態提示

    /// 讓使用者看得到：瞄準誰、是否已抓取、接下來會做什麼。
    private func refreshChip() {
        let text: String?
        if isUncertain {
            text = "看不清楚，已暫停動作"
        } else {
            switch uiMode {
            case .overview:
                text = "總覽：指向視窗，握拳或捏合選取"
            case .palette:
                text = paletteSelector.highlighted
                    .flatMap { i in paletteLayout.flatMap { $0.items.indices.contains(i) ? $0.items[i].title : nil } }
                    .map { "握拳或捏合：\($0)" } ?? "指向項目，握拳或捏合確認"
            case .normal:
                if gestures.isExpanding, let hint = gestures.hint {
                    text = hint
                } else if let grabbed = engine.grabbed {
                    if let hint = engine.flickHint {
                        text = engine.flickOnRelease ? "現在放手就會：\(hint)" : "再快一點就會：\(hint)"
                    } else {
                        text = "已抓取：\(grabbed.ownerName)・張開手放下"
                    }
                } else if gestures.isPalmArmed, let hint = gestures.hint {
                    text = hint
                } else if mode == .twoHand, let hint = gestures.hint {
                    text = hint
                } else if let hovered = engine.hovered {
                    text = "瞄準：\(hovered.ownerName)・握拳或捏合抓取"
                } else {
                    text = nil
                }
            }
        }
        let anchor = uiMode == .normal ? engine.lastPointer : (modalHistory.last?.point ?? engine.lastPointer)
        engine.overlay.showChip(text, near: anchor)
    }

    /// 使用者視角空間 → Mac 的 Quartz 全域座標。
    private func quartz(_ userView: CGPoint, now: TimeInterval, smoothed: Bool) -> CGPoint {
        let dragging = handGrabActive || isLockedByHand
        let normalized = CameraPointMapper.screenPoint(userView: userView, region: region.mappingRegion(reach: reach),
                                                       allowHorizontalOverflow: dragging && horizontalPair != nil)
        let point = smoothed ? filter.filter(normalized, at: now) : normalized
        var result = CameraPointMapper.quartzPoint(normalized: point, in: boundsProvider())
        if let pointer = handoffPointer {
            handoff = CameraPointMapper.Handoff(pointer: pointer, mapped: result, now: now)
            handoffPointer = nil
        }
        if let handoff { result = handoff.position(result, dragging: dragging, now: now) }
        if smoothed { result = pointerStabilizer.apply(result) }   // 手停住時的微小抖動不要讓光球跟著晃
        return clamp(result)
    }

    /// 讓點落在所有顯示器的聯集內：抓著視窗時可以連續跨過 Mac ↔ 副螢幕的邊界，空隙中的點會夾回最近的螢幕。
    private func clamp(_ point: CGPoint) -> CGPoint {
        QuartzGeometry.clamp(point, to: engine.displayMonitor.displays)
    }

    // MARK: 顯示文字

    var summary: String {
        guard let hand = trackedHand else { return "沒有可用的手" }
        let side = Self.sideName(hand.chirality)
        let source: String = switch activeSource {
        case .mac: "Mac 鏡頭"
        case .pad: "iPad 鏡頭"
        case nil: "—"
        }
        return "\(source)・\(side)・\(Self.postureName(hand.posture))"
    }

    static func postureName(_ posture: HandPosture) -> String {
        switch posture {
        case .point: "劍指"
        case .pinch: "捏合"
        case .openPalm: "五指張開"
        case .fist: "握拳"
        case .threeFingers: "三指併攏"
        case .other: "其他"
        case .unknown: "無法判斷"
        }
    }
}
