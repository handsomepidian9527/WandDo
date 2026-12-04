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
}

/// 依「手部模式」挑出要使用的手，**絕不讓兩隻手搶同一顆光球**。
///
/// - 左右手由 Vision 的 chirality 嚴格區分。同一個 chirality 出現多隻時只留信心度最高的一隻。
/// - `rightOnly` / `leftOnly`：只看指定的手；chirality 不明（unknown）的手也忽略。
/// - `autoSingle`：記住第一隻出現的手；它還在（或消失不到 `stickyTimeout`）時，另一隻手一律忽略。
/// - `twoHand`：兩隻都回傳。主要的手是正在做瞄準／捏合的那一隻，並維持「黏著」，不會在兩隻手之間跳動。
public struct HandSelector: Sendable {
    public var mode: HandMode { didSet { if mode != oldValue { resetSticky() } } }
    /// 如果在你的環境裡左右手顛倒了，就打開。
    public var invertChirality: Bool
    /// 黏著的手消失多久之後，才允許換成另一隻。
    public var stickyTimeout: TimeInterval = 1.0

    private enum Identity: Equatable { case left, right, unknown }
    private var sticky: Identity?
    private var stickySeen: TimeInterval = 0

    public init(mode: HandMode = .autoSingle, invertChirality: Bool = false) {
        self.mode = mode
        self.invertChirality = invertChirality
    }

    public mutating func resetSticky() {
        sticky = nil
    }

    public mutating func select(_ hands: [HandObservation], now: TimeInterval) -> HandSelection {
        // 1. 套用左右互換，並讓每個身分只剩信心度最高的一隻。
        var best: [Identity: HandObservation] = [:]
        for var hand in hands {
            if invertChirality { hand.chirality = hand.chirality?.opposite }
            let id = identity(of: hand)
            if let existing = best[id], existing.confidence >= hand.confidence { continue }
            best[id] = hand
        }

        switch mode {
        case .rightOnly:
            return HandSelection(primary: best[.right])
        case .leftOnly:
            return HandSelection(primary: best[.left])

        case .autoSingle:
            if let s = sticky, now - stickySeen <= stickyTimeout {
                // 黏著的手還在就用它；不在就等，不要換成另一隻手。
                if let hand = best[s] {
                    stickySeen = now
                    return HandSelection(primary: hand)
                }
                return .none
            }
            guard let (id, hand) = best.max(by: { $0.value.confidence < $1.value.confidence }) else { return .none }
            sticky = id
            stickySeen = now
            return HandSelection(primary: hand)

        case .twoHand:
            let all = best.values.sorted { $0.confidence > $1.confidence }
            guard !all.isEmpty else { return .none }
            let primary = choosePrimary(all)
            sticky = identity(of: primary)
            stickySeen = now
            let secondary = all.first { identity(of: $0) != identity(of: primary) }
            return HandSelection(primary: primary, secondary: secondary)
        }
    }

    /// 兩隻手裡誰負責瞄準：正在做瞄準／捏合姿勢的優先；都沒有就用上次的；再沒有就右手。
    private func choosePrimary(_ hands: [HandObservation]) -> HandObservation {
        if hands.count == 1 { return hands[0] }
        let active = hands.filter { $0.posture == .point || $0.posture == .pinch }
        if active.count == 1 { return active[0] }
        let pool = active.isEmpty ? hands : active
        if let s = sticky, let hand = pool.first(where: { identity(of: $0) == s }) { return hand }
        return pool.first { $0.chirality == .right } ?? pool[0]
    }

    private func identity(of hand: HandObservation) -> Identity {
        switch hand.chirality {
        case .left: .left
        case .right: .right
        case nil: .unknown
        }
    }
}
