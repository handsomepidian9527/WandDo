import CoreGraphics
import Foundation

/// 手部模式。
public enum HandMode: String, Codable, CaseIterable, Sendable, Equatable {
    case rightOnly
    case leftOnly
    /// 自動鎖定第一隻出現的手，之後忽略另一隻。
    case autoSingle
    /// 雙手模式：一隻手瞄準與抓甩，兩隻手一起可以縮放視窗或散開視窗。
    case twoHand
}

/// 瞄準方式。
public enum AimStyle: String, Codable, CaseIterable, Sendable, Equatable {
    /// 劍指：食指與中指伸直併攏、其餘收起才移動光球（預設，降低打字、托下巴、喝水的誤觸）。
    case sword
    /// 自由指向／持筆：手在畫面中就跟著移動（握 Apple Pencil 時用）。
    case free
}

/// 這一幀要使用的手。
public struct HandSelection: Sendable, Equatable {
    /// 負責瞄準、抓取、拖曳的手。
    public var primary: HandObservation?
    /// 雙手模式下的另一隻手。其他模式一律是 nil（直接忽略）。
    public var secondary: HandObservation?

    public init(primary: HandObservation? = nil, secondary: HandObservation? = nil) {
        self.primary = primary
        self.secondary = secondary
    }

    public static let none = HandSelection()

    /// 可用的手數。
    public var count: Int { (primary == nil ? 0 : 1) + (secondary == nil ? 0 : 1) }
}

/// 一隻被鏡頭看到、但沒有被採用的手，被排除的原因。
public enum HandExclusion: Sendable, Equatable {
    /// 在忽略區內（例如下方的鍵盤區）。
    case ignoreZone(ActiveTrackingRegion.Edge)
    /// 「只追蹤右手／左手」模式下，這是另一隻手。
    case wrongHand
    /// 「只追蹤右手／左手」模式下，還分不出這隻是左手還是右手。
    case chiralityPending
    /// 單手模式只使用一隻手。
    case singleHandMode
    /// 和另一隻手幾乎重疊（同一隻手被偵測成兩隻）。
    case overlapping
    /// 超過兩隻手。
    case extra

    /// 簡短的白話原因。
    public var text: String {
        switch self {
        case .ignoreZone(let edge):
            let side = switch edge {
            case .bottom: "下方（鍵盤區）"
            case .top: "上方"
            case .left: "左側"
            case .right: "右側"
            }
            return "在\(side)忽略區"
        case .wrongHand: return "不是目前追蹤的那隻手"
        case .chiralityPending: return "左右待確認"
        case .singleHandMode: return "單手模式只用一隻手"
        case .overlapping: return "和另一隻手重疊"
        case .extra: return "超過兩隻手"
        }
    }
}

public enum HandRole: String, Sendable, Equatable {
    /// 瞄準、抓取、拖曳。
    case primary
    /// 雙手模式的另一隻手：加入縮放。
    case secondary
}

/// 這一幀裡，一隻被看到的手的狀態（給主控台與畫面標記）。
public struct TrackedHandReport: Sendable, Equatable {
    /// 追蹤編號。同一隻手在連續的幀之間維持同一個編號。
    public var trackID: Int
    public var hand: HandObservation
    /// 以位置與時間連續性累積出來的左右手身分。nil = 左右待確認。
    public var chirality: Chirality?
    public var role: HandRole?
    public var exclusion: HandExclusion?
}

/// 這一幀「看到幾隻」與「用了幾隻」。
public struct HandTrackingReport: Sendable, Equatable {
    public var hands: [TrackedHandReport] = []
    /// 鏡頭看到的手數。
    public var seen: Int { hands.count }
    /// 實際被採用的手數。
    public var usable: Int { hands.filter { $0.role != nil }.count }

    public init(hands: [TrackedHandReport] = []) {
        self.hands = hands
    }

    public static let empty = HandTrackingReport()
}

/// 依「手部模式」挑出要使用的手，**絕不讓兩隻手搶同一顆光球**。
///
/// 每隻手用「手掌位置＋時間」延續成一條追蹤（track），左右手身分是這條追蹤累積出來的投票結果，
/// 所以 Vision 某幾幀說不出左右（或說錯一幀），手也不會被丟掉、身分也不會跳。
///
/// - `rightOnly` / `leftOnly`：只看指定的手；還分不出左右的手先不採用。
/// - `autoSingle`：記住第一隻出現的手；它還在（或消失不到 `stickyTimeout`）時，另一隻手一律忽略。
/// - `twoHand`：兩隻都回傳。主要的手是正在做瞄準／捏合的那一隻，並維持「黏著」：
///   `rolesLocked`（已抓取、縮放中）時絕不互換；未抓取時，另一隻手要持續比出瞄準姿勢 `handoffDwell` 才換。
public struct HandSelector: Sendable {
    public var mode: HandMode { didSet { if mode != oldValue { resetSticky() } } }
    /// 如果在你的環境裡左右手顛倒了，就打開。
    public var invertChirality: Bool
    /// 黏著的手消失多久之後，才允許換成另一隻。
    public var stickyTimeout: TimeInterval = 1.0
    /// 已抓取或縮放中：主手與副手的角色固定，不因姿勢或信心變化互換。由呼叫端設定。
    public var rolesLocked = false
    /// 跨鏡頭交接時的優先左右手：待機鏡頭收到時，不沿用相反手的舊黏著，優先鎖定同一隻手。
    public var preferredChirality: Chirality?

    /// 追蹤消失多久之後就結束。比鎖定的遮蔽寬限（1.5 秒）稍長，手回來時才接得回原本的身分與角色。
    public var trackTimeout: TimeInterval = 1.6
    /// 兩幀之間手掌最多移動多遠，還算同一隻手（使用者視角空間）。
    public var maxJump = 0.3
    /// 兩隻手的左右身分互相矛盾時，只有距離這麼近才仍視為同一隻（Vision 偶爾會把一幀的左右判錯）。
    public var contradictionDistance = 0.08
    /// 手掌距離小於這個值，視為同一隻手被偵測兩次。
    public var overlapDistance = 0.06
    /// 未抓取時，另一隻手要持續瞄準這麼久才接手。
    public var handoffDwell: TimeInterval = 0.2

    public private(set) var report = HandTrackingReport.empty

    private struct Track: Sendable {
        var id: Int
        var palm: CGPoint
        var lastSeen: TimeInterval
        /// 正數偏右手、負數偏左手。
        var vote: Int
        var chirality: Chirality? { vote >= 1 ? .right : (vote <= -1 ? .left : nil) }
    }
    private var tracks: [Track] = []
    private var nextID = 1
    private var stickyID: Int?
    private var stickySeen: TimeInterval = 0
    private var secondaryID: Int?
    private var lastPair: TimeInterval = -.infinity
    private var challengerSince: TimeInterval?
    private static let maxVote = 5

    public init(mode: HandMode = .autoSingle, invertChirality: Bool = false) {
        self.mode = mode
        self.invertChirality = invertChirality
    }

    public mutating func resetSticky() {
        stickyID = nil
        secondaryID = nil
        lastPair = -.infinity
        challengerSince = nil
    }

    /// - Parameter region: 忽略區。新出現的手要整隻在有效範圍內；已追蹤的手只看手掌（含遲滯）。
    public mutating func select(_ hands: [HandObservation], region: ActiveTrackingRegion = .full, now: TimeInterval) -> HandSelection {
        tracks.removeAll { now - $0.lastSeen > trackTimeout }

        var entries: [(hand: HandObservation, track: Int?, exclusion: HandExclusion?)] = hands.map { raw in
            var h = raw
            if invertChirality { h.chirality = h.chirality?.opposite }
            return (h, nil, nil)
        }

        // 1. 配對到既有追蹤：由近到遠，一條追蹤只配一隻手。
        var pairs: [(entry: Int, track: Int, distance: Double)] = []
        for (e, entry) in entries.enumerated() {
            for (t, track) in tracks.enumerated() {
                let d = Self.distance(entry.hand.palmCenter, track.palm)
                guard d <= maxJump else { continue }
                let mismatch = entry.hand.chirality.map { track.chirality == $0.opposite } ?? false
                if mismatch && d > contradictionDistance { continue }
                // 兩手交錯時，避免距離僅差幾個像素就把角色互換。
                pairs.append((e, t, d + (mismatch && mode == .twoHand ? contradictionDistance : 0)))
            }
        }
        pairs.sort { $0.distance < $1.distance }
        var usedTracks = Set<Int>()
        for pair in pairs where entries[pair.entry].track == nil && !usedTracks.contains(pair.track) {
            entries[pair.entry].track = pair.track
            usedTracks.insert(pair.track)
        }

        // 2. 忽略區。
        for i in entries.indices {
            if let edge = region.ignoredEdge(of: entries[i].hand, tracked: entries[i].track != nil) {
                entries[i].exclusion = .ignoreZone(edge)
            }
        }

        // 3. 重疊：同一隻手被偵測兩次，留信心度高的。
        let candidates = entries.indices.filter { entries[$0].exclusion == nil }
        for a in candidates {
            for b in candidates where b > a && entries[a].exclusion == nil && entries[b].exclusion == nil {
                let distance = Self.distance(entries[a].hand.palmCenter, entries[b].hand.palmCenter)
                guard distance < overlapDistance else { continue }
                // 兩條已分開追蹤的手短暫靠近，保留角色。幾乎同一個點仍視為重複偵測。
                if mode == .twoHand, distance >= overlapDistance / 3,
                   now - lastPair <= TwoHandResize.occlusionGrace,
                   let i = entries[a].track, let j = entries[b].track,
                   [stickyID, secondaryID].contains(tracks[i].id), [stickyID, secondaryID].contains(tracks[j].id) {
                    continue
                }
                let loser = entries[a].hand.confidence >= entries[b].hand.confidence ? b : a
                entries[loser].exclusion = .overlapping
            }
        }

        // 4. 更新／建立追蹤。
        var trackIDs: [Int?] = Array(repeating: nil, count: entries.count)
        for i in entries.indices where entries[i].exclusion == nil {
            let delta = entries[i].hand.chirality.map { $0 == .right ? 1 : -1 } ?? 0
            if let t = entries[i].track {
                tracks[t].palm = entries[i].hand.palmCenter
                tracks[t].lastSeen = now
                tracks[t].vote = min(max(tracks[t].vote + delta, -Self.maxVote), Self.maxVote)
                trackIDs[i] = tracks[t].id
            } else {
                // 新的追蹤：第一幀的左右就直接採用（之後靠累積投票穩定）。
                tracks.append(Track(id: nextID, palm: entries[i].hand.palmCenter, lastSeen: now, vote: delta * 2))
                trackIDs[i] = nextID
                nextID += 1
            }
        }

        // 每隻可用的手，套上追蹤累積的左右身分。
        var live: [(index: Int, id: Int, hand: HandObservation)] = []
        for i in entries.indices {
            guard let id = trackIDs[i], let track = tracks.first(where: { $0.id == id }) else { continue }
            var h = entries[i].hand
            h.chirality = track.chirality
            entries[i].hand = h
            live.append((i, id, h))
        }

        // 5. 依模式挑選。
        var roles: [Int: HandRole] = [:]
        var modeExclusion: [Int: HandExclusion] = [:]
        let selection: HandSelection

        func pick(_ pool: [(index: Int, id: Int, hand: HandObservation)]) -> (index: Int, id: Int, hand: HandObservation)? {
            pool.first { $0.id == stickyID } ?? pool.max { $0.hand.confidence < $1.hand.confidence }
        }

        switch mode {
        case .rightOnly, .leftOnly:
            let wanted: Chirality = mode == .rightOnly ? .right : .left
            let pool = live.filter { $0.hand.chirality == wanted }
            if let chosen = pick(pool) {
                stickyID = chosen.id
                roles[chosen.index] = .primary
                selection = HandSelection(primary: chosen.hand)
            } else {
                selection = .none
            }
            for l in live where roles[l.index] == nil {
                modeExclusion[l.index] = l.hand.chirality == nil ? .chiralityPending : (l.hand.chirality == wanted ? .extra : .wrongHand)
            }

        case .autoSingle:
            var chosen: (index: Int, id: Int, hand: HandObservation)?
            if let pref = preferredChirality, !rolesLocked {
                // 跨鏡頭交接：優先接同一隻手，並避免把相反的手當成接手對象。
                chosen = live.filter { $0.hand.chirality == pref }.max { $0.hand.confidence < $1.hand.confidence }
                    ?? live.filter { $0.hand.chirality == nil }.max { $0.hand.confidence < $1.hand.confidence }
            } else if let s = stickyID, now - stickySeen <= stickyTimeout {
                // 黏著的手還在就用它；不在就等，不要換成另一隻手。
                chosen = live.first { $0.id == s }
            } else {
                chosen = live.max { $0.hand.confidence < $1.hand.confidence }
            }
            if let chosen {
                stickyID = chosen.id
                stickySeen = now
                roles[chosen.index] = .primary
                selection = HandSelection(primary: chosen.hand)
            } else {
                selection = .none
            }
            for l in live where roles[l.index] == nil { modeExclusion[l.index] = .singleHandMode }

        case .twoHand:
            let ordered = live.sorted { $0.hand.confidence > $1.hand.confidence }
            let primaryEntry = choosePrimary(ordered, now: now)
            let others = ordered.filter { $0.id != primaryEntry?.id }
            // 副手：優先沿用上次的副手，否則信心度最高的另一隻。
            let secondaryEntry = others.first { $0.id == secondaryID } ?? others.first
            secondaryID = secondaryEntry?.id ?? secondaryID
            if primaryEntry != nil, secondaryEntry != nil { lastPair = now }
            if let p = primaryEntry { roles[p.index] = .primary }
            if let s = secondaryEntry { roles[s.index] = .secondary }
            for l in live where roles[l.index] == nil { modeExclusion[l.index] = .extra }
            selection = HandSelection(primary: primaryEntry?.hand, secondary: secondaryEntry?.hand)
        }

        // 6. 報告。
        report = HandTrackingReport(hands: entries.indices.map { i in
            TrackedHandReport(
                trackID: trackIDs[i] ?? 0,
                hand: entries[i].hand,
                chirality: entries[i].hand.chirality,
                role: roles[i],
                exclusion: entries[i].exclusion ?? modeExclusion[i])
        })
        return selection
    }

    /// 雙手模式：誰負責瞄準。
    private mutating func choosePrimary(_ hands: [(index: Int, id: Int, hand: HandObservation)], now: TimeInterval) -> (index: Int, id: Int, hand: HandObservation)? {
        func active(_ h: HandObservation) -> Bool { h.posture == .point || h.posture == .pinch }
        let current = hands.first { $0.id == stickyID }
        let stickyAlive = stickyID != nil && tracks.contains { $0.id == stickyID }

        // 跨鏡頭交接（待機鏡頭）：優先把主手對齊到另一顆鏡頭正在抓取的那隻手，避免接錯手。
        if let pref = preferredChirality, !rolesLocked {
            challengerSince = nil
            if let matched = hands.first(where: { $0.hand.chirality == pref }) {
                if matched.id != stickyID {
                    if matched.id == secondaryID { secondaryID = stickyID }
                    stickyID = matched.id
                }
                stickySeen = now
                return matched
            }
            if current?.hand.chirality == pref.opposite {
                return nil
            }
        }

        // 已抓取或縮放中：角色固定。主手暫時看不到就回報沒有主手（不拿副手頂替，視窗才不會跳到另一隻手）。
        if rolesLocked || (current == nil && now - lastPair <= TwoHandResize.occlusionGrace), stickyID != nil {
            challengerSince = nil
            if let current {
                stickySeen = now
                return current
            }
            // 原本的主手追蹤已經結束（消失太久）：只接受「不是副手」的那隻手。
            if !stickyAlive, let fresh = hands.first(where: { $0.id != secondaryID }) {
                stickyID = fresh.id
                stickySeen = now
                return fresh
            }
            return nil
        }

        // 第一次（或原本的主手已經消失很久）：直接選。
        if current == nil, !(stickyAlive && now - stickySeen <= stickyTimeout) {
            challengerSince = nil
            let pool = hands.filter { active($0.hand) }
            let chosen = (pool.count == 1 ? pool[0] : nil)
                ?? (pool.isEmpty ? hands : pool).first { $0.hand.chirality == .right }
                ?? (pool.isEmpty ? hands : pool).first
            if let chosen {
                if chosen.id == secondaryID { secondaryID = stickyID }
                stickyID = chosen.id
                stickySeen = now
            }
            return chosen
        }

        // 另一隻手持續做瞄準／捏合，而主手沒有（或看不到）：一段時間後才換手。
        let currentActive = current.map { active($0.hand) } ?? false
        if !currentActive, let challenger = hands.first(where: { $0.id != stickyID && active($0.hand) }) {
            if challengerSince == nil { challengerSince = now }
            if let since = challengerSince, now - since >= handoffDwell {
                challengerSince = nil
                secondaryID = stickyID
                stickyID = challenger.id
                stickySeen = now
                return challenger
            }
        } else {
            challengerSince = nil
        }
        if current != nil { stickySeen = now }
        return current
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        hypot(Double(a.x - b.x), Double(a.y - b.y))
    }
}
