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

    // MARK: 狀態（給主控台顯示）

    /// 目前負責驅動光球的鏡頭。
    private(set) var activeSource: CameraSource?
    /// 目前追蹤的那隻手。
    private(set) var trackedHand: HandObservation?
    private(set) var isLockedByHand = false
    /// iPad 鏡頭協作是否正在送資料。
    private(set) var padCameraActive = false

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

    /// 鏡頭影像的寬高比。Mac 鏡頭以 640×480 擷取。
    private static let cameraAspect = 4.0 / 3.0

    init(engine: WandDoEngine) {
        self.engine = engine
        var configuration = HandInteractionConfiguration()
        configuration.aspectRatio = Self.cameraAspect
        interaction = HandInteractionEngine(configuration: configuration)
        smoothing = 0.5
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
    func clearLocal() { macReading = nil; macSelector.resetSticky() }
    func clearRemote() { padReading = nil; padSelector.resetSticky(); padCameraActive = false }

    private func reading(from frame: HandFrame, selector: inout HandSelector) -> DualCameraFusion.Reading {
        let now = ProcessInfo.processInfo.systemUptime
        // 忽略區：位於鍵盤區等範圍內的手，不喚醒光球、不觸發任何手勢。
        let visible = frame.hands.filter { !region.isIgnored($0) }
        return DualCameraFusion.Reading(selection: selector.select(visible, now: now), time: now)
    }

    // MARK: 鎖定狀態同步

    /// 視窗引擎的鎖定狀態改變（Squeeze 鎖定、快揮後自動解鎖、鎖定失敗）。
    func noteLock(_ state: LockState) {
        interaction.noteExternalLock(state.isLocked, now: ProcessInfo.processInfo.systemUptime)
        isLockedByHand = state.isLocked
        if !state.isLocked { filter.reset() }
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
        if activeSource != fused.source { activeSource = fused.source }
        if trackedHand != fused.selection.primary { trackedHand = fused.selection.primary }

        for event in interaction.update(fused.selection, now: now) {
            handle(event, now: now)
        }
    }

    private func handle(_ event: HandInteractionEvent, now: TimeInterval) {
        switch event {
        case .aim(let point), .drag(let point):
            engine.hover(at: quartz(point, now: now, smoothed: true), source: .local)

        case .aimLost:
            filter.reset()
            if let last = engine.lastPointer { engine.hover(at: last, ended: true) }

        case .lock(let point):
            // 鎖定位置不經過濾波：它本來就是捏合之前的穩定位置。
            engine.beginGrab(at: quartz(point, now: now, smoothed: false))

        case .reanchor(let point):
            engine.reanchorDrag(at: quartz(point, now: now, smoothed: true))

        case .unlock(let reason):
            engine.endGrab()
            switch reason {
            case .openPalm: onEvent?("五指張開：解鎖")
            case .pinch: onEvent?("再次捏合：解鎖")
            case .handLost: onEvent?("手離開畫面超過 1.5 秒：自動解鎖")
            }

        case .scatter:
            SystemActions.missionControl()
            onEvent?("視窗散開（Mission Control）")

        case .switchSpace(let direction):
            SystemActions.switchSpace(direction)
            onEvent?(direction == .left ? "切換到左邊的桌面" : "切換到右邊的桌面")

        case .resizeBegan:
            engine.beginResize()

        case .resize(let scale):
            engine.updateResize(scale: scale)

        case .resizeEnded:
            engine.endResize()
        }
    }

    /// 使用者視角空間 → Mac 的 Quartz 全域座標。
    private func quartz(_ userView: CGPoint, now: TimeInterval, smoothed: Bool) -> CGPoint {
        let normalized = CameraPointMapper.screenPoint(userView: userView, region: region.mappingRegion(reach: reach))
        let point = smoothed ? filter.filter(normalized, at: now) : normalized
        return CameraPointMapper.quartzPoint(normalized: point, in: boundsProvider())
    }

    // MARK: 顯示文字

    var summary: String {
        guard let hand = trackedHand else { return "沒有偵測到手" }
        let side: String = switch hand.chirality {
        case .left: "左手"
        case .right: "右手"
        case nil: "手"
        }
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
