import AppKit
import WandDoCore

/// Hover / Grab / Action 的實際執行者。
/// Pad 連線（`ControlServer`）、鏡頭魔杖與本機 Debug 預覽都呼叫同一組方法。
///
/// 注意：這裡**不做授權檢查**。授權由 `PeerAuthorizer` 在 `ControlServer` 把關，
/// 未核准的連線指令永遠到不了這一層。
@MainActor
final class WandDoEngine {
    /// 指標位置的來源。快揮由「產生位置的那一端」判定，避免同一個動作被判定兩次。
    enum InputSource {
        /// Mac 本機：鏡頭魔杖或滑鼠。快揮在 Mac 判定。
        case local
        /// iPad 觸控／懸浮。快揮在 iPad 判定，並以 `action` 訊息送來。
        case remote
    }

    private static let dragRate = 50.0         // Hz，介於 30–60
    private static let flickArmDelay = 0.25    // 鎖定後的緩衝：避免捏筆當下的手抖被誤判為快揮

    let displayMonitor: DisplayMonitor
    let scanner: WindowScanner
    let overlay: MagicOrbOverlayController
    private let ax = AXWindowController()

    private(set) var hovered: WindowInfo?
    private(set) var grabbed: WindowInfo?
    /// 最近一次指標位置（任何來源）。空中捏合沒有座標時，就用它決定要鎖哪個視窗。
    private(set) var lastPointer: CGPoint?
    private var lastTarget: WindowInfo?
    private var lastTargetTime = Date.distantPast
    /// 沒有抓取時，上一個 Hover 目標可被 Action 使用的秒數。Debug 預覽會設為無限。
    var targetTTL: TimeInterval = 3

    // 拖曳
    private var edgeTarget: QuartzGeometry.EdgeTarget?
    private var drag: WindowDragSession?
    private var dragStartDisplay: DisplayID?
    private var dragLimiter = RateLimiter(hertz: WandDoEngine.dragRate)
    private var pendingOrigin: CGPoint?
    private var lastOrigin: CGPoint?
    private var dragInFlight = false
    private var trailingFlush: Task<Void, Never>?

    // 雙手縮放
    private var resizeBase: CGRect?
    private var resizeMaxSize = CGSize(width: 4000, height: 3000)
    private var resizeLimiter = RateLimiter(hertz: 30)
    private var resizeInFlight = false
    private var pendingResizeFrame: CGRect?

    // 本機快揮判定
    var flickConfiguration = WandDoEngine.defaultLocalFlickConfiguration {
        didSet { localTracker.configuration = flickConfiguration }
    }
    private var localTracker = FlickTracker(configuration: WandDoEngine.defaultLocalFlickConfiguration)
    private var flickArmedAt: TimeInterval = 0

    /// 本機（Mac 螢幕座標）的預設門檻。單位是 Quartz 點／秒，和 iPad 的視圖點不同。
    static let defaultLocalFlickConfiguration: FlickConfiguration = {
        var c = FlickConfiguration()
        c.flickSpeed = 1500
        c.castSpeed = 3500
        c.minimumDistance = 150
        // 手勢瞄準時，緩慢掃過整個螢幕不應該被當成快揮：要求動作夠直，且甩出前有短暫的停頓。
        c.minimumStraightness = 0.8
        c.restBeforeDuration = 0.15
        return c
    }()

    /// 人類可讀的事件訊息（動作紀錄）。
    var onEvent: ((String) -> Void)?
    /// 面板或總覽開啟時，Pencil Squeeze 要當成「確認」，而不是抓取視窗。回傳 true 代表已處理。
    var modalConfirm: (() -> Bool)?
    /// 鎖定中的快揮動作預覽（給提示用）。`flickOnRelease` 時是「現在放手就會做的動作」，
    /// 否則是「再快一點就會做的動作」。
    private(set) var flickHint: String?
    /// 這次抓取是不是「放手時才判斷快甩」（純手勢抓取：張開手放下，放手前約 100 毫秒的速度決定排版或拋飛）。
    /// Apple Pencil Squeeze 或 iPad 抓取則維持「抓著快甩立刻觸發」。
    private(set) var flickOnRelease = false

    // 雙手縮放（免先抓取）
    private var expandWindow: WindowInfo?
    /// 鎖定狀態改變（含失敗原因）。會被同步給 iPad 與主控台。
    var onLockChange: ((LockState) -> Void)?

    init(displayMonitor: DisplayMonitor, overlay: MagicOrbOverlayController) {
        self.displayMonitor = displayMonitor
        self.scanner = WindowScanner(displayMonitor: displayMonitor)
        self.overlay = overlay
    }

    // MARK: 目標

    /// 目前動作要作用的視窗：抓取中的視窗，否則 TTL 內最後一次 Hover 的視窗。
    var currentTarget: WindowInfo? {
        if let grabbed { return grabbed }
        guard Date().timeIntervalSince(lastTargetTime) <= targetTTL else { return nil }
        return lastTarget
    }

    private func remember(_ window: WindowInfo) {
        lastTarget = window
        lastTargetTime = Date()
    }

    // MARK: Hover

    /// - Parameter previewWindowID: 穩定後的瞄準目標（`TargetStabilizer`）。有值時，高亮與目標都用它，而不是游標正下方的視窗。
    func hover(at position: CGPoint, ended: Bool = false, source: InputSource = .local, previewWindowID: WindowID? = nil) {
        guard position.isFinite else { return }
        if ended {
            // 抓著視窗時不要讓光球淡出。
            if grabbed == nil { overlay.hoverEnded() }
            return
        }
        lastPointer = position
        let now = ProcessInfo.processInfo.systemUptime

        // 縮放中：視窗大小由雙手決定，光球照常顯示，但不拖曳視窗。
        if resizeBase != nil, let current = grabbed {
            overlay.show(orbAt: position, highlight: current.frame, grabbed: true)
            return
        }

        // 已鎖定：視窗跟著指標走。
        if let drag, var current = grabbed {
            current.frame = drag.frame(for: position)
            grabbed = current
            updateDrag(origin: drag.origin(for: position), now: now)
            edgeTarget = source == .local && flickOnRelease ? QuartzGeometry.edgeTarget(at: position, displays: displayMonitor.displays) : nil
            overlay.showSnapPreview(edgeTarget?.frame)
            overlay.show(orbAt: position, highlight: current.frame, grabbed: true)
            if source == .local { evaluateLocalFlick(at: position, now: now) }
            return
        }

        let window = previewWindowID.flatMap { scanner.window(id: $0) } ?? scanner.topWindow(at: position)
        hovered = window
        if let window { remember(window) }
        overlay.show(orbAt: position, highlight: window?.frame, grabbed: false)
    }

    // MARK: 鎖定（Squeeze）

    /// - Parameter position: 抓取位置。nil 代表筆在空中沒有座標，使用最近一次光球（鏡頭魔杖）瞄準的位置。
    func beginGrab(at position: CGPoint?, windowID: WindowID? = nil, flickOnRelease: Bool = false) {
        if grabbed != nil { return }   // 已鎖定（重複的 Squeeze）
        self.flickOnRelease = flickOnRelease
        if let modalConfirm, modalConfirm() {
            // 面板或總覽開啟中：這一下 Squeeze 是「確認」。告訴 iPad 沒有鎖定任何東西。
            onLockChange?(LockState(isLocked: false))
            return
        }

        guard Permissions.isAccessibilityGranted else {
            Permissions.promptAccessibility()
            fail("需要「輔助使用」權限才能鎖定與移動視窗", needsAccessibility: true)
            return
        }
        guard let point = position ?? lastPointer else {
            self.flickOnRelease = false
            fail("還沒有光球位置：請先用鏡頭魔杖或滑鼠瞄準一個視窗")
            return
        }
        scanner.invalidate()
        guard let target = windowID.flatMap({ scanner.window(id: $0) }) ?? scanner.topWindow(at: point) else {
            self.flickOnRelease = false
            fail("光球下方沒有可鎖定的視窗")
            return
        }

        let session = WindowDragSession(windowFrame: target.frame, grabPoint: point)
        grabbed = target
        drag = session
        dragStartDisplay = target.displayID
        dragLimiter.reset()
        pendingOrigin = nil
        lastOrigin = target.frame.origin
        localTracker.configuration = flickConfiguration
        localTracker.begin()
        flickHint = nil
        flickArmedAt = ProcessInfo.processInfo.systemUptime + Self.flickArmDelay
        remember(target)

        overlay.show(orbAt: point, highlight: target.frame, grabbed: true)
        emit("鎖定：\(describe(target))")
        onLockChange?(LockState(isLocked: true, appName: target.ownerName, windowTitle: target.title))

        // AX 元素在背景配對；失敗就立刻解鎖並說明原因。
        let siblings = scanner.windows(maxAge: 1).filter { $0.pid == target.pid }
        Task {
            var target = target
            var siblings = siblings
            // 原生全螢幕的視窗切不動：先退出全螢幕，等動畫完成，再用新的位置重新對齊。
            if await ax.exitFullScreenIfNeeded(window: target, siblings: siblings) {
                scanner.invalidate()
                let windows = scanner.windows(maxAge: 0)
                guard grabbed != nil, let refreshed = windows.first(where: { $0.id == target.id }) else {
                    abortGrab("視窗在退出全螢幕後消失了")
                    return
                }
                target = refreshed
                siblings = windows.filter { $0.pid == refreshed.pid }
                grabbed = refreshed
                drag = WindowDragSession(windowFrame: refreshed.frame, grabPoint: lastPointer ?? CGPoint(x: refreshed.frame.midX, y: refreshed.frame.midY))
                lastOrigin = refreshed.frame.origin
                emit("已退出 \(target.ownerName) 的全螢幕")
            }
            switch await ax.beginDrag(window: target, siblings: siblings) {
            case .done: break
            case .notTrusted:
                abortGrab("需要「輔助使用」權限才能移動視窗", needsAccessibility: true)
            case .windowNotFound:
                abortGrab("\(target.ownerName) 的這個視窗無法被控制（可能不是標準視窗）")
            case .failed(let message):
                abortGrab(message)
            }
        }
    }

    /// 放開視窗（張開手、放開筆身、手離開、或連線中斷）。
    /// - Parameter releasedAt: 純手勢抓取專用：手開始張開的時間。放手之前約 100 毫秒帶著明顯速度，就順勢排版或拋飛。
    func endGrab(releasedAt: TimeInterval? = nil) {
        guard let window = grabbed else {
            overlay.hoverEnded()
            return
        }
        let currentDisplay = QuartzGeometry.display(mostlyContaining: window.frame, in: displayMonitor.displays)?.id
        let crossedDisplay = dragStartDisplay != nil && currentDisplay != dragStartDisplay
        if !crossedDisplay, flickOnRelease, let releasedAt, drag != nil,
           let result = localTracker.peek(now: releasedAt, castTargets: castTargets(for: window)) {
            completeWithFlick(result, window: window)
            return
        }
        if !crossedDisplay, flickOnRelease, releasedAt != nil, drag != nil, let target = edgeTarget {
            completeEdgeDrop(target, window: window)
            return
        }
        finishDrag(of: window, completedAction: nil, wasDragging: drag != nil)
        emit("放開：\(describe(window))")
        overlay.hoverEnded()
    }

    private func abortGrab(_ message: String, needsAccessibility: Bool = false) {
        guard grabbed != nil else { return }
        clearDragState()
        grabbed = nil
        flickHint = nil
        flickOnRelease = false
        overlay.hoverEnded()
        fail(message, needsAccessibility: needsAccessibility)
    }

    private func fail(_ message: String, needsAccessibility: Bool = false) {
        emit(message)
        onLockChange?(LockState(isLocked: false, message: message, needsAccessibilityPermission: needsAccessibility))
    }

    // MARK: 拖曳

    private func updateDrag(origin: CGPoint, now: TimeInterval) {
        pendingOrigin = origin
        lastOrigin = origin
        if dragLimiter.shouldFire(at: now) {
            pumpDrag()
        } else {
            scheduleTrailingFlush()   // 指標停下來時，補送最後一個位置
        }
    }

    private func pumpDrag() {
        guard !dragInFlight, let origin = pendingOrigin else { return }
        pendingOrigin = nil
        dragInFlight = true
        Task {
            await ax.drag(to: origin)
            dragInFlight = false
            if pendingOrigin != nil { pumpDrag() }
        }
    }

    private func scheduleTrailingFlush() {
        trailingFlush?.cancel()
        trailingFlush = Task {
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            pumpDrag()
        }
    }

    private func clearDragState() {
        edgeTarget = nil
        overlay.showSnapPreview(nil)
        trailingFlush?.cancel()
        pendingOrigin = nil
        drag = nil
        resizeBase = nil
        pendingResizeFrame = nil
        localTracker.cancel()
    }

    /// 結束拖曳：送出最後位置，必要時修正跨螢幕造成的尺寸鉗制，然後解鎖。
    /// - Parameter wasDragging: 還在拖曳中。若 iPad 已經送來排版／Cast 並停止了拖曳，就不能再把視窗移回拖曳的最後位置。
    private func finishDrag(of window: WindowInfo, completedAction: WindowAction?, wasDragging: Bool) {
        let finalOrigin = wasDragging ? lastOrigin : nil
        let startDisplay = dragStartDisplay
        flickHint = nil
        flickOnRelease = false
        clearDragState()
        grabbed = nil
        remember(window)
        onLockChange?(LockState(isLocked: false, appName: window.ownerName, windowTitle: window.title, completedAction: completedAction))

        Task {
            if let finalOrigin { await ax.drag(to: finalOrigin) }
            await ax.endDrag()
            guard wasDragging else { return }
            await fixSizeAfterDrop(window: window, startDisplay: startDisplay)
        }
    }

    /// 視窗被拖到不同解析度的螢幕後，依 `Size → Position → Size` 讓它完整落在目標螢幕內，避免超框被系統彈回原螢幕。
    private func fixSizeAfterDrop(window: WindowInfo, startDisplay: DisplayID?) async {
        guard let target = QuartzGeometry.display(mostlyContaining: window.frame, in: displayMonitor.displays),
              target.id != startDisplay
        else { return }
        try? await Task.sleep(for: .milliseconds(60))
        scanner.invalidate()
        let windows = scanner.windows(maxAge: 0)
        guard let current = windows.first(where: { $0.id == window.id }) else { return }
        let plan = WindowMovePlan(desiredFrame: window.frame, targetBounds: target.visibleBounds)
        _ = await ax.perform(.move(plan), window: current, siblings: windows.filter { $0.pid == current.pid })
    }

    /// 以目前的指標位置重新對齊拖曳：視窗不動，只重算「指標相對於視窗」的偏移。
    /// 手被遮蔽後重新出現、或追蹤點改變時使用，避免視窗瞬間跳走。
    func reanchorDrag(at pointer: CGPoint) {
        guard drag != nil, let current = grabbed, pointer.isFinite else { return }
        localTracker.begin()
        edgeTarget = nil
        flickHint = nil
        flickArmedAt = ProcessInfo.processInfo.systemUptime + Self.flickArmDelay
        drag = WindowDragSession(windowFrame: current.frame, grabPoint: pointer)
        lastOrigin = current.frame.origin
        pendingOrigin = nil
    }

    // MARK: 縮放的 AX 寫入

    private func pumpResize() {
        guard !resizeInFlight, let frame = pendingResizeFrame else { return }
        pendingResizeFrame = nil
        resizeInFlight = true
        Task {
            await ax.setFrame(frame)
            resizeInFlight = false
            if pendingResizeFrame != nil, resizeBase != nil { pumpResize() }
        }
    }

    // MARK: 雙手縮放（免先抓取）

    /// 開始雙手縮放。目標視窗：最近瞄準的視窗；沒有就用 `point`（兩手中點）下的視窗；再沒有就用最上層的視窗。
    /// 不會鎖定視窗，也不會通知 iPad「已鎖定」：縮放只是一次連續的雙手動作。
    /// - Returns: 目標視窗；沒有可縮放的視窗時是 nil。
    @discardableResult
    func beginExpand(near point: CGPoint?, displayID: DisplayID? = nil) -> WindowInfo? {
        guard Permissions.isAccessibilityGranted else {
            Permissions.promptAccessibility()
            emit("需要「輔助使用」權限才能縮放視窗")
            return nil
        }
        // 先前的抓取剛被放開（雙手接手）：記得它的視窗。
        let hadGrab = grabbed != nil
        scanner.invalidate()
        // 換螢幕後，舊的瞄準紀錄和最上層視窗都可能仍在另一塊螢幕：先找指定螢幕上的視窗，找不到就退回全部視窗。
        let all = scanner.windows(maxAge: 0)
        let onDisplay = all.filter { displayID == nil || $0.displayID == displayID }
        let windows = onDisplay.isEmpty ? all : onDisplay
        guard let target = currentTarget.flatMap({ t in windows.first { $0.id == t.id } })
            ?? point.flatMap({ p in windows.first { $0.frame.contains(p) } })
            ?? windows.first
        else {
            emit("沒有可縮放的視窗")
            return nil
        }
        expandWindow = target
        resizeBase = target.frame
        pendingResizeFrame = nil
        if let display = QuartzGeometry.display(mostlyContaining: target.frame, in: displayMonitor.displays) {
            resizeMaxSize = display.visibleBounds.size
        }
        resizeLimiter.reset()
        remember(target)
        let siblings = windows.filter { $0.pid == target.pid }
        Task {
            if hadGrab { try? await Task.sleep(for: .milliseconds(120)) }   // 等前一次放開的 AX 操作收尾
            if await ax.exitFullScreenIfNeeded(window: target, siblings: siblings) {
                emit("已退出 \(target.ownerName) 的全螢幕")
            }
            switch await ax.beginDrag(window: target, siblings: siblings) {
            case .done: break
            case .notTrusted: abortExpand("需要「輔助使用」權限才能縮放視窗")
            case .windowNotFound: abortExpand("\(target.ownerName) 的這個視窗無法被控制（可能不是標準視窗）")
            case .failed(let message): abortExpand(message)
            }
        }
        emit("雙手縮放：\(describe(target))")
        return target
    }

    private func abortExpand(_ message: String) {
        guard expandWindow != nil else { return }
        expandWindow = nil
        resizeBase = nil
        pendingResizeFrame = nil
        emit(message)
    }

    func updateExpand(scale: Double) {
        guard let base = resizeBase, expandWindow != nil else { return }
        let frame = TwoHandResize.frame(base: base, scale: scale, maximumSize: resizeMaxSize)
        pendingResizeFrame = frame
        overlay.show(orbAt: lastPointer, highlight: frame, grabbed: true)
        if resizeLimiter.shouldFire(at: ProcessInfo.processInfo.systemUptime) { pumpResize() }
    }

    /// 結束雙手縮放。`commit` 不是 nil 時，順勢最大化或最小化。
    func endExpand(commit: WindowAction?) {
        guard let window = expandWindow else { return }
        pumpResize()                       // 送出最後一個尺寸
        expandWindow = nil
        resizeBase = nil
        remember(window)
        let lastFrame = pendingResizeFrame
        pendingResizeFrame = nil
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            if let lastFrame { await ax.setFrame(lastFrame) }   // 還在傳送中的最後一個尺寸不要漏掉
            await ax.endDrag()
            if let commit { await perform(commit, windowID: window.id) }
        }
        overlay.hoverEnded()
        emit(commit.map { "雙手縮放完成：\(label($0))" } ?? "雙手縮放完成：\(describe(window))")
    }

    var isExpanding: Bool { expandWindow != nil }

    // MARK: 本機快揮

    private func evaluateLocalFlick(at position: CGPoint, now: TimeInterval) {
        guard now >= flickArmedAt, let window = grabbed else { return }
        localTracker.record(VelocitySample(time: now, position: position))
        let targets = castTargets(for: window)
        if flickOnRelease {
            // 放手才判斷：這裡只預覽「現在放手會做什麼」。
            flickHint = localTracker.peek(now: now, castTargets: targets).map { label($0.action) }
            return
        }
        guard let result = localTracker.peek(now: now, castTargets: targets) else {
            // 還沒達到門檻：看看再快一點會是什麼，讓使用者知道現在這個動作是「接近快揮」。
            flickHint = localTracker.peek(now: now, castTargets: targets, speedScale: 0.55).map { label($0.action) }
            return
        }
        completeWithFlick(result, window: window)
    }

    private func completeEdgeDrop(_ target: QuartzGeometry.EdgeTarget, window: WindowInfo) {
        let finalOrigin = lastOrigin
        clearDragState()
        grabbed = nil
        flickOnRelease = false
        flickHint = nil
        Task {
            if let finalOrigin { await ax.drag(to: finalOrigin) }
            await ax.endDrag()
            if let frame = target.frame {
                scanner.invalidate()
                let windows = scanner.windows(maxAge: 0)
                if let current = windows.first(where: { $0.id == window.id }) {
                    let plan = WindowMovePlan(desiredFrame: frame, targetBounds: frame)
                    _ = await ax.perform(.move(plan), window: current, siblings: windows.filter { $0.pid == current.pid })
                }
            } else {
                await perform(target.action, windowID: window.id)
            }
            onLockChange?(LockState(isLocked: false, appName: window.ownerName, windowTitle: window.title, completedAction: target.action))
            overlay.hoverEnded()
        }
    }

    /// 先停止拖曳，再執行排版／Cast，最後自動解鎖。
    private func completeWithFlick(_ result: FlickResult, window: WindowInfo) {
        flickHint = nil
        flickOnRelease = false
        clearDragState()
        grabbed = nil
        Task {
            await ax.endDrag()
            await perform(result.action, windowID: window.id)
            onLockChange?(LockState(isLocked: false, appName: window.ownerName, windowTitle: window.title, completedAction: result.action))
        }
    }

    private func castTargets(for window: WindowInfo) -> [FlickDirection: DisplayID] {
        guard let display = QuartzGeometry.display(mostlyContaining: window.frame, in: displayMonitor.displays) else { return [:] }
        let neighbors = QuartzGeometry.neighborDisplays(of: display.id, in: displayMonitor.displays)
        if let start = dragStartDisplay, start != display.id {
            return neighbors.filter { $0.value != start }
        }
        return neighbors
    }

    // MARK: Action

    func perform(_ action: WindowAction, windowID: WindowID? = nil) async {
        // iPad 端判定的快揮：先停止拖曳，避免和排版互相搶位置。
        if grabbed != nil, drag != nil {
            clearDragState()
            await ax.endDrag()
        }
        scanner.invalidate()
        var windows = scanner.windows(maxAge: 0)
        guard var target = windowID.flatMap({ id in windows.first { $0.id == id } })
            ?? currentTarget.flatMap({ t in windows.first { $0.id == t.id } })
        else {
            emit("沒有可操作的目標視窗")
            return
        }
        // 原生全螢幕的視窗：先退出全螢幕再排版或拋飛，並用退出後的位置重新規劃。
        if await ax.exitFullScreenIfNeeded(window: target, siblings: windows.filter { $0.pid == target.pid }) {
            scanner.invalidate()
            windows = scanner.windows(maxAge: 0)
            guard let refreshed = windows.first(where: { $0.id == target.id }) else {
                emit("視窗在退出全螢幕後消失了")
                return
            }
            target = refreshed
            emit("已退出 \(target.ownerName) 的全螢幕")
        }
        guard let plan = WindowActionPlanner.plan(action: action, windowFrame: target.frame, displays: displayMonitor.displays) else {
            emit("無法執行「\(label(action))」：\(describe(target))")
            return
        }
        let siblings = windows.filter { $0.pid == target.pid }

        switch await ax.perform(plan, window: target, siblings: siblings) {
        case .done:
            break
        case .notTrusted:
            Permissions.promptAccessibility()
            emit("需要「輔助使用」權限才能移動視窗")
            onLockChange?(LockState(isLocked: false, message: "需要「輔助使用」權限", needsAccessibilityPermission: true))
            return
        case .windowNotFound:
            emit("找不到可控制的視窗（\(target.ownerName) 可能不是標準視窗）")
            return
        case .failed(let message):
            emit(message)
        }

        if case .move = plan { activate(pid: target.pid) }

        // 給 App 一點時間套用，再讀回最新位置做回饋。
        try? await Task.sleep(for: .milliseconds(90))
        scanner.invalidate()
        let updated = scanner.window(id: target.id)
        let finalFrame = updated?.frame ?? target.frame
        if let updated { remember(updated) }

        let center = CGPoint(x: finalFrame.midX, y: finalFrame.midY)
        if case .minimize = plan {
            overlay.hoverEnded()
        } else {
            overlay.show(orbAt: center, highlight: finalFrame, grabbed: false)
        }
        emit("\(label(action))：\(describe(target))")
    }

    /// 預設的 Cast 目標：離目標視窗所在螢幕最近的另一個螢幕。
    func defaultCastTarget(for window: WindowInfo? = nil) -> DisplayID? {
        guard let target = window ?? currentTarget,
              let source = QuartzGeometry.display(mostlyContaining: target.frame, in: displayMonitor.displays)
        else { return nil }
        let sc = CGPoint(x: source.bounds.midX, y: source.bounds.midY)
        return displayMonitor.displays
            .filter { $0.id != source.id }
            .min { hypot($0.bounds.midX - sc.x, $0.bounds.midY - sc.y) < hypot($1.bounds.midX - sc.x, $1.bounds.midY - sc.y) }?
            .id
    }

    /// 在主螢幕中央顯示光球（Debug 用）。
    func showDemoOrb() {
        guard let main = displayMonitor.displays.first(where: \.isPrimary) ?? displayMonitor.displays.first else { return }
        overlay.show(orbAt: CGPoint(x: main.bounds.midX, y: main.bounds.midY), highlight: nil, grabbed: false)
    }

    /// 連線中斷等情況：放開視窗並清掉狀態。
    func reset() {
        if expandWindow != nil { endExpand(commit: nil) }
        if grabbed != nil { endGrab() }
        hovered = nil
        overlay.hoverEnded()
    }

    // MARK: 文字

    private func activate(pid: Int32) {
        NSRunningApplication(processIdentifier: pid)?.activate()
    }

    private func emit(_ message: String) {
        onEvent?(message)
    }

    private func describe(_ window: WindowInfo) -> String {
        if let title = window.title { return "\(window.ownerName)「\(title)」" }
        return window.ownerName
    }

    private func label(_ action: WindowAction) -> String {
        switch action {
        case .snapLeft: "左半屏"
        case .snapRight: "右半屏"
        case .maximize: "最大化"
        case .minimize: "最小化"
        case .cast(let id): "拋到螢幕 \(displayMonitor.display(id: id)?.name ?? String(id))"
        }
    }
}
