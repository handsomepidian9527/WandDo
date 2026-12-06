import AppKit
import Foundation
import Observation
import WandDoCore

/// 手勢輸入的總指揮：
///
/// ```
/// Mac 鏡頭 ┐                                                    ┌─ 光球 / 拖曳 / 鎖定 / 解鎖
///          ├─ 忽略區 ─ 慣用手過濾 ─ 雙鏡頭融合 ─ 手勢狀態機 ───┼─ 縮放（雙手）
/// iPad 鏡頭 ┘   (各自一份選手狀態)                              └─ Mission Control / 切桌面
/// ```
///
/// 所有判斷都在 `WandDoCore` 的純邏輯裡；這裡只負責把結果換成座標並呼叫視窗引擎與系統動作。
@MainActor
@Observable
final class HandCoordinator {
    // MARK: 設定（由 AppModel 同步）

    var mode: HandMode = .autoSingle {
        didSet {
            macSelector.mode = mode
            padSelector.mode = mode
            interaction.configuration.twoHandEnabled = mode == .twoHand
            fusion.configuration.preferTwoHands = mode == .twoHand
        }
    }
    var aimStyle: AimStyle = .sword {
        didSet { interaction.configuration.aimStyle = aimStyle }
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
    var smoothing = 0.5 {
        didSet { filter.minCutoff = 3.0 - 2.5 * min(max(smoothing, 0), 1) }
    }

    /// 辨識信心低於這個值，就當作「看不清楚」：暫停所有動作，只保留預覽。
    var minimumConfidence: Float = 0.35 {
        didSet { interaction.configuration.minimumConfidence = minimumConfidence }
    }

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
    /// 雙手縮放走到哪一步。
    private(set) var twoHandStatus: TwoHandStatus = .off
    /// 每個鏡頭「看到幾隻、用了幾隻、為什麼沒用」。約每 0.2 秒更新一次（給主控台，不必每幀重畫）。
    private(set) var macReport = HandTrackingReport.empty
    private(set) var padReport = HandTrackingReport.empty

    @ObservationIgnored var boundsProvider: () -> CGRect = { .zero }
    @ObservationIgnored var onEvent: ((String) -> Void)?

    // MARK: 內部

    @ObservationIgnored private let engine: WandDoEngine
    @ObservationIgnored private var macSelector = HandSelector()
    @ObservationIgnored private var padSelector = HandSelector()
    @ObservationIgnored private var fusion = DualCameraFusion()
    @ObservationIgnored private var interaction: HandInteractionEngine
    @ObservationIgnored private var filter = OneEuroFilter2D(minCutoff: 1.75, beta: 12)
    @ObservationIgnored private var macReading: DualCameraFusion.Reading?
    @ObservationIgnored private var padReading: DualCameraFusion.Reading?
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
        var configuration = HandInteractionConfiguration()
        configuration.aspectRatio = Self.cameraAspect
        interaction = HandInteractionEngine(configuration: configuration)
        smoothing = 0.5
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

    func ingestLocal(_ frame: HandFrame) {
        macReading = reading(from: frame, selector: &macSelector)
        process()
    }

    func ingestRemote(_ frame: HandFrame) {
        let now = ProcessInfo.processInfo.systemUptime
        lastPadFrame = now
        if !padCameraActive { padCameraActive = true }
        padReading = reading(from: frame, selector: &padSelector)
        process()
    }

    /// 鏡頭被關閉或 iPad 離線：清掉該端的資料。
    func clearLocal() { macReading = nil; macSelector.resetSticky(); macReport = .empty }
    func clearRemote() { padReading = nil; padSelector.resetSticky(); padCameraActive = false; padReport = .empty }

    private func reading(from frame: HandFrame, selector: inout HandSelector) -> DualCameraFusion.Reading {
        let now = ProcessInfo.processInfo.systemUptime
        // 已抓取或縮放中：主手與副手的角色固定，不因姿勢或信心變化互換。
        selector.rolesLocked = interaction.isLocked
        // 忽略區在選手時一起判斷，被排除的手會留下原因，而不是當作沒看到。
        return DualCameraFusion.Reading(selection: selector.select(frame.hands, region: region, now: now), time: now)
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
        interaction.noteExternalLock(state.isLocked, now: ProcessInfo.processInfo.systemUptime)
        isLockedByHand = state.isLocked
        if !state.isLocked { filter.reset(); pointerStabilizer.reset() }
    }

    /// Apple Pencil 的 Squeeze：面板或總覽開啟時當作「確認」。回傳 true 代表已處理。
    func confirmFromPencil() -> Bool {
        guard uiMode != .normal else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        interaction.exitModal(now: now)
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
        let fused = fusion.update(mac: macReading, pad: padReading, now: now)
        if activeSource != fused.source {
            // 兩個鏡頭沒有互相校正：換鏡頭時，縮放與拖曳都以新鏡頭重新對齊。
            if activeSource != nil, fused.source != nil { interaction.noteSourceChanged() }
            activeSource = fused.source
        }
        if trackedHand != fused.selection.primary { trackedHand = fused.selection.primary }

        for event in interaction.update(fused.selection, now: now) {
            handle(event, now: now)
        }
        if twoHandStatus != interaction.twoHandStatus {
            twoHandStatus = interaction.twoHandStatus
            if mode == .twoHand, interaction.isLocked { refreshChip() }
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
        let report = activeSource == .pad ? padSelector.report : macSelector.report
        let mapping = region.mappingRegion(reach: reach)
        let bounds = boundsProvider()
        let minimum = minimumConfidence
        var markers: [MagicOrbOverlayController.HandMarker] = []
        for entry in report.hands {
            // 被排除的手只在抓取中（正在做雙手操作）才標出來，平常不打擾。
            if entry.role == nil && !interaction.isLocked { continue }
            let hand = entry.hand
            let anchor = hand.posture == .pinch ? hand.pinchPoint : hand.pointTip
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
                let posture = entry.role == .primary ? interaction.primaryStablePosture : interaction.secondaryStablePosture
                let role: String = switch (entry.role, interaction.isLocked) {
                case (.primary, true): "拖曳"
                case (.secondary, true): interaction.isResizing ? "縮放" : "準備加入縮放"
                case (.primary, false): "瞄準"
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

    private func handle(_ event: HandInteractionEvent, now: TimeInterval) {
        switch event {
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

        case .drag(let point):
            engine.hover(at: quartz(point, now: now, smoothed: true), source: .local)
            refreshChip()

        case .aimLost:
            filter.reset()
            pointerStabilizer.reset()
            targetStabilizer.reset()
            engine.overlay.showChip(nil, near: nil)
            if let last = engine.lastPointer { engine.hover(at: last, ended: true) }

        case .lock(let point):
            // 鎖定位置不經過濾波：它本來就是捏合之前的穩定位置。
            // 抓的是使用者剛才看到被高亮的那個視窗（穩定目標），不是捏合瞬間游標剛好蓋到的視窗。
            let position = clamp(CameraPointMapper.quartzPoint(
                normalized: CameraPointMapper.screenPoint(userView: point, region: region.mappingRegion(reach: reach)),
                in: boundsProvider()))
            engine.beginGrab(at: position, windowID: targetStabilizer.currentID)

        case .reanchor(let point):
            engine.reanchorDrag(at: quartz(point, now: now, smoothed: true))

        case .unlock(let reason):
            engine.endGrab()
            targetStabilizer.reset()
            switch reason {
            case .openPalm: onEvent?("五指張開：解鎖")
            case .pinch: onEvent?("再次捏合：解鎖")
            case .handLost: onEvent?("手離開畫面超過 1.5 秒：自動解鎖")
            }
            engine.overlay.showChip("已放開", near: engine.lastPointer)

        case .scatter:
            uiMode = .overview
            modalHistory.removeAll()
            SystemActions.missionControl()
            onEvent?("視窗總覽：指向視窗並捏合選取，張開手掌取消")

        case .switchSpace(let direction):
            SystemActions.switchSpace(direction)
            onEvent?(direction == .left ? "切換到左邊的桌面" : "切換到右邊的桌面")

        case .resizeBegan:
            engine.beginResize()

        case .resize(let scale):
            engine.updateResize(scale: scale)

        case .resizeEnded:
            engine.endResize()

        case .uncertain(let uncertain):
            isUncertain = uncertain
            if uncertain {
                engine.overlay.showChip("看不清楚，已暫停動作", near: engine.lastPointer)
            } else {
                refreshChip()
            }

        case .openPalette:
            openPalette(now: now)

        case .confirm:
            confirm(now: now)

        case .cancel:
            cancel()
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
        guard let display else { interaction.exitModal(now: now); uiMode = .normal; return }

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
        engine.overlay.showChip("指向項目，捏合確認", near: CGPoint(x: layout.frame.midX, y: layout.frame.maxY))
        onEvent?("浮動面板：指向項目並捏合確認，張開手掌取消")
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
            interaction.enter(.overview, now: now)
            uiMode = .overview
            modalHistory.removeAll()
            SystemActions.missionControl()
            onEvent?("視窗總覽：指向視窗並捏合選取，張開手掌取消")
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
                text = "總覽：指向視窗，捏合選取"
            case .palette:
                text = paletteSelector.highlighted
                    .flatMap { i in paletteLayout.flatMap { $0.items.indices.contains(i) ? $0.items[i].title : nil } }
                    .map { "捏合：\($0)" } ?? "指向項目，捏合確認"
            case .normal:
                if engine.grabbed != nil, mode == .twoHand, let status = interaction.twoHandStatus.text {
                    text = status
                } else if let grabbed = engine.grabbed {
                    text = engine.flickHint.map { "再快一點就會：\($0)" } ?? "已抓取：\(grabbed.ownerName)"
                } else if let hovered = engine.hovered {
                    text = interaction.isPinchPending ? "準備抓取：\(hovered.ownerName)" : "瞄準：\(hovered.ownerName)・捏合抓取"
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
        let normalized = CameraPointMapper.screenPoint(userView: userView, region: region.mappingRegion(reach: reach))
        let point = smoothed ? filter.filter(normalized, at: now) : normalized
        var result = CameraPointMapper.quartzPoint(normalized: point, in: boundsProvider())
        if smoothed { result = pointerStabilizer.apply(result) }   // 手停住時的微小抖動不要讓光球跟著晃
        return clamp(result)
    }

    /// 讓點落在某個螢幕內：多螢幕之間有縫隙或排列不規則時，不會掉到沒有畫面的地方。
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
