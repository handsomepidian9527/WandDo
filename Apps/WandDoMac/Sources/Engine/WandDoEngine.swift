import AppKit
import WandDoCore

/// Hover / Grab / Action 的實際執行者。
/// Pad 連線（`ControlServer`）與本機 Debug 預覽都呼叫同一組方法，所以 Debug 測到的就是真實路徑。
///
/// 注意：這裡**不做授權檢查**。授權由 `PeerAuthorizer` 在 `ControlServer` 把關，
/// 未核准的連線指令永遠到不了這一層。
@MainActor
final class WandDoEngine {
    let displayMonitor: DisplayMonitor
    let scanner: WindowScanner
    let overlay: MagicOrbOverlayController
    private let ax = AXWindowController()

    private(set) var hovered: WindowInfo?
    private(set) var grabbed: WindowInfo?
    private var lastTarget: WindowInfo?
    private var lastTargetTime = Date.distantPast
    /// 沒有抓取時，上一個 Hover 目標可被 Action 使用的秒數。
    /// 快甩抬筆後 Hover 會中斷，Action 稍後才到，所以需要保留。Debug 預覽會設為無限。
    var targetTTL: TimeInterval = 3

    /// 人類可讀的事件訊息（給 Debug 面板與選單顯示）。
    var onEvent: ((String) -> Void)?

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

    func hover(at position: CGPoint, ended: Bool = false) {
        guard position.isFinite else { return }
        if ended {
            overlay.hoverEnded()
            return
        }
        let window = scanner.topWindow(at: position)
        hovered = window
        if let window, grabbed == nil { remember(window) }

        // 抓取中維持高亮在被抓的視窗上，並刷新它的最新 frame。
        if let current = grabbed {
            grabbed = scanner.window(id: current.id) ?? current
        }
        overlay.show(orbAt: position, highlight: (grabbed ?? window)?.frame, grabbed: grabbed != nil)
    }

    // MARK: Grab（Squeeze）

    func beginGrab(at position: CGPoint, windowID: WindowID? = nil) {
        guard position.isFinite else { return }
        scanner.invalidate()
        let target = windowID.flatMap { scanner.window(id: $0) } ?? scanner.topWindow(at: position) ?? hovered
        grabbed = target
        if let target { remember(target) }
        overlay.show(orbAt: position, highlight: target?.frame, grabbed: true)
        emit(target.map { "抓取：\(describe($0))" } ?? "抓取：游標下沒有視窗")
    }

    /// 放開後保留目標一小段時間，讓稍後才到達的 Action 仍能找到它。
    func endGrab() {
        if let grabbed { remember(grabbed) }
        grabbed = nil
        overlay.hoverEnded()
    }

    // MARK: Action

    func perform(_ action: WindowAction, windowID: WindowID? = nil) async {
        scanner.invalidate()
        let windows = scanner.windows(maxAge: 0)
        guard let target = windowID.flatMap({ id in windows.first { $0.id == id } })
            ?? currentTarget.flatMap({ t in windows.first { $0.id == t.id } })
        else {
            emit("沒有可操作的目標視窗")
            return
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
        if let updated { remember(updated); if grabbed != nil { grabbed = updated } }

        let center = CGPoint(x: finalFrame.midX, y: finalFrame.midY)
        if case .cast = action {
            overlay.playCast(from: CGPoint(x: target.frame.midX, y: target.frame.midY), to: center)
        }
        if case .minimize = plan {
            overlay.hoverEnded()
        } else {
            overlay.show(orbAt: center, highlight: finalFrame, grabbed: false)
        }
        emit("\(label(action))：\(describe(target))")
    }

    /// 預設的 Cast 目標：離目標視窗所在螢幕最近的另一個螢幕。
    func defaultCastTarget() -> DisplayID? {
        guard let target = currentTarget,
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

    /// 連線中斷等情況：清掉抓取狀態。
    func reset() {
        grabbed = nil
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
