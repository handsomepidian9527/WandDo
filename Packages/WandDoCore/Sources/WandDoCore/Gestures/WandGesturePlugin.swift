import CoreGraphics
import Foundation

// 外掛式手勢架構。
//
// 每個手勢是一個獨立的 Swift 檔，實作 `WandGesturePlugin`：
//   - 輸入：`GestureInput`（正規化後的手部狀態＋時間戳，座標一律是「使用者視角空間」0...1）。
//   - 輸出：`GestureOutput`（標準化的 `WandCommand`＋是否正在進行）。
// 手勢本身不碰任何 UI、視窗或系統 API；Mac App 只負責把 `WandCommand` 換成實際動作。
// 想新增手勢？看 CONTRIBUTING.md。

public enum HorizontalDirection: String, Sendable, Equatable {
    case left
    case right
}

/// 總覽與浮動面板開啟時，一般手勢暫停，改由 `ModalPickGesture` 負責確認與取消。
public enum HandUIMode: Sendable, Equatable {
    case normal
    case overview
    case palette
}

/// 手離開抓取的原因。
public enum GrabRelease: Sendable, Equatable {
    /// 手張開（穩定）。`openedAt` 是開始張開的時間：快甩要用這之前的速度判斷，張手本身的動作不算。
    case released(openedAt: TimeInterval)
    /// 手變成其他姿勢，超過防抖緩衝。
    case postureLost
    /// 手消失超過遮蔽寬限。
    case handLost
    /// 雙手手勢接手了。視窗留在原地。
    case superseded
}

/// 手勢輸出的標準化動作指令。位置是使用者視角空間。
public enum WandCommand: Sendable, Equatable {
    /// 光球應該在這裡。
    case aim(CGPoint)
    /// 手離開了：光球可以淡出。
    case aimLost
    /// 抓住光球瞄準的視窗。位置取抓取動作開始之前的瞄準位置（握拳本身會讓手晃動）。
    case grabBegan(at: CGPoint)
    /// 以這個位置重新對齊拖曳（視窗不動，只重算抓取偏移），避免視窗瞬間跳走。
    case grabReanchor(CGPoint)
    /// 抓著的視窗應該跟著這個位置移動。
    case grabMoved(CGPoint)
    case grabEnded(GrabRelease)
    /// 雙手開始拉開／合攏。
    case expandBegan
    /// 相對於開始時的倍率。
    case expandScale(Double)
    /// 結束。`commit` 不是 nil 時，表示拉得夠大（最大化）或縮得夠小（最小化）。
    case expandEnded(finalScale: Double, commit: WindowAction?)
    /// 雙手張掌向外一撥：視窗散開（Mission Control）。
    case missionControl
    /// 單掌橫拂。
    case palmSwipe(HorizontalDirection)
    /// 辨識信心不足（true）或恢復（false）。
    case uncertain(Bool)
    /// 總覽或面板中，抓取動作＝確認目前指到的項目。引擎已回到一般模式。
    case confirm
    /// 總覽或面板中，橫拂或逾時＝取消。引擎已回到一般模式。
    case cancel
}

/// 一隻手在這一幀的狀態。
public struct GestureHand: Sendable, Equatable {
    public var observation: HandObservation
    /// 防抖後的姿勢（新姿勢要連續維持一小段時間才會成為穩定姿勢）。
    public var stablePosture: HandPosture?
    /// 關鍵點（拇指尖、食指尖、手腕、中指根部）夠清楚。
    public var keyJointsClear: Bool

    public init(observation: HandObservation, stablePosture: HandPosture?, keyJointsClear: Bool = true) {
        self.observation = observation
        self.stablePosture = stablePosture
        self.keyJointsClear = keyJointsClear
    }

    /// 自然握拳或捏合：抓住的姿勢。
    public var isGrabbing: Bool { stablePosture == .pinch || stablePosture == .fist }
    /// 抓握中，容許穩定姿勢還沒建立（手剛從遮擋回來，防抖要再等一下）：這時改看原始姿勢。
    /// 只給「已經在進行」的手勢判斷續行用，開始與放開仍然只看穩定姿勢。
    public var isGrabbingNow: Bool {
        let posture = stablePosture ?? observation.posture
        return posture == .pinch || posture == .fist
    }
    /// 手掌中心：不受手指開合影響，所以抓取、拖曳與縮放都用它，張手或握拳時位置不會跳。
    public var palm: CGPoint { observation.palmCenter }

    /// 瞄準點。徒手用手掌中心；持筆時用握筆處（拇指與食指中點）。
    public func aimPoint(penMode: Bool) -> CGPoint {
        penMode ? observation.pinchPoint : observation.palmCenter
    }
}

/// 傳給每個手勢外掛的輸入。
public struct GestureInput: Sendable {
    public var now: TimeInterval
    /// 負責瞄準、抓取、拖曳的手。信心不足時是 nil（見 `isUncertain`）。
    public var primary: GestureHand?
    /// 雙手模式的另一隻手。
    public var secondary: GestureHand?
    /// 鏡頭看得到手，但辨識信心不足。此時不要鎖定、放開或觸發動作，維持原狀。
    public var isUncertain: Bool
    public var twoHandEnabled: Bool
    /// 持筆模式：握筆本身像捏合或握拳，所以純手勢抓取停用，只用 Apple Pencil Squeeze。
    public var penMode: Bool
    public var aspectRatio: Double
    public var minimumConfidence: Float
    public var mode: HandUIMode
    public var modalSince: TimeInterval
    public var modalTimeout: TimeInterval
    public var modalArmDelay: TimeInterval
    /// 視窗已經被 Apple Pencil Squeeze（或 iPad）鎖住：手只負責帶著視窗移動。
    public var externalGrab: Bool
    /// 剛放開視窗或剛結束雙手縮放：這個時間之前，不判定橫拂、散開等一次性手勢，
    /// 免得一個甩手動作同時觸發兩件事。
    public var quietUntil: TimeInterval
    /// 有優先權更高的手勢正在進行：這個手勢必須結束自己的狀態，且不輸出新動作。
    public var isSuppressed: Bool
    /// 驅動的鏡頭換了就加一。兩個鏡頭的座標沒有互相校正，進行中的手勢要以新鏡頭重新對齊（視窗與尺寸才不會跳）。
    public var sourceEpoch: Int
    /// 是否啟用單掌橫拂（目前因實機易誤觸先預設停用，待後續重構）。
    public var palmSwipeEnabled: Bool

    public init(
        now: TimeInterval, primary: GestureHand? = nil, secondary: GestureHand? = nil, isUncertain: Bool = false,
        twoHandEnabled: Bool = false, penMode: Bool = false, aspectRatio: Double = 1, minimumConfidence: Float = 0.35,
        mode: HandUIMode = .normal, modalSince: TimeInterval = 0, modalTimeout: TimeInterval = 12, modalArmDelay: TimeInterval = 0.4,
        externalGrab: Bool = false, quietUntil: TimeInterval = -.infinity, isSuppressed: Bool = false, sourceEpoch: Int = 0,
        palmSwipeEnabled: Bool = true
    ) {
        self.now = now
        self.primary = primary
        self.secondary = secondary
        self.isUncertain = isUncertain
        self.twoHandEnabled = twoHandEnabled
        self.penMode = penMode
        self.aspectRatio = aspectRatio
        self.minimumConfidence = minimumConfidence
        self.mode = mode
        self.modalSince = modalSince
        self.modalTimeout = modalTimeout
        self.modalArmDelay = modalArmDelay
        self.externalGrab = externalGrab
        self.quietUntil = quietUntil
        self.isSuppressed = isSuppressed
        self.sourceEpoch = sourceEpoch
        self.palmSwipeEnabled = palmSwipeEnabled
    }
}

public struct GestureOutput: Sendable, Equatable {
    public var commands: [WandCommand]
    /// 正在進行中（例如抓著視窗、雙手縮放中）。進行中的手勢會讓優先權比它低的手勢暫停。
    public var engaged: Bool

    public init(commands: [WandCommand] = [], engaged: Bool = false) {
        self.commands = commands
        self.engaged = engaged
    }

    public static let idle = GestureOutput()
}

/// 手勢外掛。每個手勢一個檔案、一個型別。
///
/// 規則：
/// - 型別是值型別（`struct`），狀態放在自己的屬性裡，`update` 用 `mutating`。
/// - 只依賴 `GestureInput`，不讀時鐘、不碰 UI；時間一律用 `input.now`，這樣單元測試才能用假時間。
/// - `input.isSuppressed` 為 true 時，結束自己進行中的狀態，且不輸出新的動作。
public protocol WandGesturePlugin: Sendable {
    /// 唯一識別碼（例如 "grabThrow"）。註冊時同名的外掛會被取代。
    var id: String { get }
    /// 數字越大越先處理，也越有優先權：進行中（`engaged`）的外掛會讓後面的外掛暫停。
    var priority: Int { get }
    /// 給畫面的一行簡短提示（沒有就是 nil）。
    var hint: String? { get }
    mutating func update(_ input: GestureInput) -> GestureOutput
    /// 清掉所有內部狀態（手消失、切換模式、暫停手勢時）。
    mutating func reset()
}

extension WandGesturePlugin {
    public var hint: String? { nil }
}

/// 手勢外掛註冊表。依優先權由高到低處理；某個外掛進行中，其餘較低優先權的外掛會被標示為 `isSuppressed`。
public struct GesturePluginRegistry: Sendable {
    public private(set) var plugins: [any WandGesturePlugin] = []
    /// 這一幀進行中的外掛 id（最高優先權的那一個）。
    public private(set) var engagedID: String?

    public init(_ plugins: [any WandGesturePlugin] = []) {
        for plugin in plugins { register(plugin) }
    }

    public var ids: [String] { plugins.map(\.id) }

    /// 註冊（同名取代）。
    public mutating func register(_ plugin: any WandGesturePlugin) {
        plugins.removeAll { $0.id == plugin.id }
        plugins.append(plugin)
        plugins.sort { $0.priority > $1.priority }
    }

    public mutating func unregister(id: String) {
        plugins.removeAll { $0.id == id }
    }

    public mutating func reset() {
        for i in plugins.indices { plugins[i].reset() }
        engagedID = nil
    }

    public mutating func update(_ input: GestureInput) -> [WandCommand] {
        var commands: [WandCommand] = []
        var suppressed = input.isSuppressed
        var engaged: String?
        for i in plugins.indices {
            var local = input
            local.isSuppressed = suppressed
            let output = plugins[i].update(local)
            commands.append(contentsOf: output.commands)
            if output.engaged, !suppressed {
                suppressed = true
                engaged = plugins[i].id
            }
        }
        engagedID = engaged
        return commands
    }

    /// 目前要顯示的提示：進行中的外掛優先，其次依優先權。
    public var hint: String? {
        if let engagedID, let hint = plugins.first(where: { $0.id == engagedID })?.hint { return hint }
        return plugins.lazy.compactMap(\.hint).first
    }
}

/// 兩隻手的「自然握拳或捏合」判斷共用的小工具：瞄準期間的位置歷史，供抓取時回推「握拳之前」的位置。
public struct AimTracker: Sendable {
    /// 手穩定出現在可瞄準狀態多久，才算進入瞄準。
    public var entryDwell: TimeInterval
    public private(set) var presentSince: TimeInterval?
    public private(set) var lastAimTime: TimeInterval?
    private var history: [(time: TimeInterval, point: CGPoint)] = []

    public init(entryDwell: TimeInterval = 0.15) {
        self.entryDwell = entryDwell
    }

    public mutating func reset() {
        presentSince = nil
        lastAimTime = nil
        history.removeAll()
    }

    /// 手不在可瞄準狀態（手消失、姿勢是抓取、被暫停）。
    public mutating func lose() {
        presentSince = nil
    }

    /// 手在可瞄準狀態。回傳是否已經穩定進入瞄準。
    public mutating func feed(point: CGPoint, now: TimeInterval) -> Bool {
        if presentSince == nil { presentSince = now }
        guard let since = presentSince, now - since >= entryDwell else { return false }
        history.append((now, point))
        history.removeAll { now - $0.time > 1.0 }
        lastAimTime = now
        return true
    }

    /// 回推 `lookback` 秒前的瞄準位置；沒有就用最後一個。
    public func point(before now: TimeInterval, lookback: TimeInterval) -> CGPoint? {
        let target = now - lookback
        return history.last(where: { $0.time <= target })?.point ?? history.last?.point
    }
}

/// 單掌橫拂偵測（PalmSwipeGesture 與 ModalPickGesture 共用）。
public struct SwipeDetector: Sendable {
    public var window: TimeInterval = 0.4
    public var minimumDistance = 0.22
    public var minimumDuration: TimeInterval = 0.12
    /// 水平平均速度下限（每秒，使用者視角空間）。要「快速」才算，慢慢移動手只是在瞄準。
    public var minimumSpeed = 0.9
    public var cooldown: TimeInterval = 1.0
    /// 啟用短區間速度檢查，避免起手前停頓把平均速度稀釋掉（保留 ModalPickGesture 原行為）。
    public var useSubWindow = false

    private var samples: [(time: TimeInterval, point: CGPoint)] = []
    private var lastSwipe: TimeInterval = -.infinity

    public init() {}

    public mutating func reset() { samples.removeAll() }

    public func hasActiveMotion(now: TimeInterval) -> Bool {
        guard let last = samples.last, now - last.time <= 0.08 else { return false }
        let recent = samples.filter { now - $0.time <= 0.20 }
        guard let first = recent.first else { return false }
        return abs(Double(last.point.x - first.point.x)) >= 0.08
    }

    public mutating func feed(point: CGPoint, now: TimeInterval, aspectRatio: Double) -> HorizontalDirection? {
        samples.append((now, point))
        samples.removeAll { now - $0.time > window }
        guard samples.count >= 3, let last = samples.last, now - lastSwipe >= cooldown else { return nil }
        if useSubWindow {
            for i in stride(from: samples.count - 2, through: 0, by: -1) {
                let first = samples[i]
                let duration = last.time - first.time
                guard duration >= minimumDuration else { continue }
                let dx = Double(last.point.x - first.point.x)
                let dy = Double(last.point.y - first.point.y) / aspectRatio
                guard abs(dx) >= minimumDistance,
                      abs(dy) <= abs(dx) * 0.6,
                      abs(dx) / duration >= minimumSpeed,
                      isConsistentDirection(from: i, sign: dx > 0 ? 1 : -1)
                else { continue }
                lastSwipe = now
                samples.removeAll()
                return dx > 0 ? .right : .left
            }
            return nil
        }
        guard let first = samples.first else { return nil }
        let dx = Double(last.point.x - first.point.x)
        let dy = Double(last.point.y - first.point.y) / aspectRatio   // 與 x 同尺度
        let duration = last.time - first.time
        guard duration >= minimumDuration,
              abs(dx) >= minimumDistance,
              abs(dy) <= abs(dx) * 0.6,
              abs(dx) / duration >= minimumSpeed
        else { return nil }
        lastSwipe = now
        samples.removeAll()
        return dx > 0 ? .right : .left
    }

    private func isConsistentDirection(from startIndex: Int, sign: Double) -> Bool {
        var extreme = Double(samples[startIndex].point.x) * sign
        for j in startIndex..<samples.count {
            let projected = Double(samples[j].point.x) * sign
            if projected < extreme - 0.06 { return false }
            if projected > extreme { extreme = projected }
        }
        return true
    }
}

/// 姿勢防抖：新姿勢要連續維持 `debounce` 才會變成「穩定姿勢」。
/// 手短暫消失（單幀掉偵測）時，穩定姿勢會保留一小段時間，避免重新出現時被當成新的手勢邊緣。
struct PostureDebouncer: Sendable {
    private(set) var stable: HandPosture?
    private var candidate: HandPosture?
    private var candidateSince: TimeInterval = 0
    private var lastSeen: TimeInterval = -.infinity
    /// 消失超過這麼久，穩定姿勢才清除。
    private let clearAfter: TimeInterval = 0.4

    mutating func reset() {
        stable = nil
        candidate = nil
        lastSeen = -.infinity
    }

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
