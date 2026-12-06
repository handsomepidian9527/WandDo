import Foundation

/// 判斷目前的螢幕設定能不能提供「Mac 與 iPad 各顯示不同內容」的真正雙螢幕工作空間。
///
/// WandDo 串流的是 **macOS 已經存在的顯示器**，不會自己建立第二個桌面。要讓 iPad 當獨立的副螢幕，
/// 系統必須有第二個顯示器，而且處於**延伸模式**（不是鏡像），並且串流的是那個副螢幕。
public struct WorkspaceDisplayState: Sendable, Equatable {
    public var id: DisplayID
    public var name: String
    public var isPrimary: Bool
    /// 屬於某個鏡像組（鏡像模式下，兩個顯示器顯示同一個畫面）。
    public var isMirrored: Bool

    public init(id: DisplayID, name: String, isPrimary: Bool, isMirrored: Bool) {
        self.id = id
        self.name = name
        self.isPrimary = isPrimary
        self.isMirrored = isMirrored
    }
}

public struct WorkspaceAssessment: Sendable, Equatable {
    public enum Status: Sendable, Equatable {
        /// 沒有任何顯示器資訊。
        case noDisplays
        /// 只有一個螢幕：沒有第二個桌面可以串流。
        case singleDisplay
        /// 系統是鏡像模式：iPad 顯示的會和 Mac 一樣。
        case mirrored
        /// 有多個螢幕，但串流的是主螢幕：iPad 看到的是 Mac 的主畫面，不是獨立的副螢幕。
        case streamingPrimary
        /// 延伸模式，且串流的是副螢幕：Mac 與 iPad 各自顯示不同內容。
        case extended(streamedName: String)
    }

    public var status: Status
    /// 可以進行「兩邊顯示不同內容」的流程。
    public var isReady: Bool { if case .extended = status { true } else { false } }
    public var headline: String
    /// 白話的下一步指引。
    public var guidance: [String]

    public static func assess(displays: [WorkspaceDisplayState], streamedID: DisplayID?) -> WorkspaceAssessment {
        guard !displays.isEmpty else {
            return WorkspaceAssessment(status: .noDisplays, headline: "找不到顯示器", guidance: [])
        }
        if displays.count == 1 {
            return WorkspaceAssessment(
                status: .singleDisplay,
                headline: "只有一個螢幕，iPad 還沒有獨立的桌面",
                guidance: [
                    "WandDo 串流的是「已經存在的 Mac 顯示器」，不會自己建立第二個桌面。",
                    "請先在 macOS 建立一個延伸顯示器：接上實體螢幕，或用 BetterDisplay 建立虛擬螢幕（需自行安裝；基本功能對非商業用途免費，詳細以官方說明為準）。",
                    "建好後到「系統設定 > 顯示器」確認它是「延伸顯示器」而不是鏡像，WandDo 會自動改串流這個副螢幕。",
                    "不建議用 Sidecar：它會接管整個 iPad，WandDo 的 iPad App 就沒辦法同時顯示串流並接收 Apple Pencil。",
                ]
            )
        }
        if displays.contains(where: \.isMirrored) {
            return WorkspaceAssessment(
                status: .mirrored,
                headline: "目前是鏡像模式，iPad 會顯示和 Mac 一樣的畫面",
                guidance: [
                    "到「系統設定 > 顯示器」，把副螢幕改成「用作延伸顯示器」，Mac 與 iPad 才會各自顯示不同內容。",
                ]
            )
        }
        guard let streamed = displays.first(where: { $0.id == streamedID }) else {
            return WorkspaceAssessment(status: .noDisplays, headline: "尚未選擇要串流的顯示器", guidance: [])
        }
        if streamed.isPrimary {
            return WorkspaceAssessment(
                status: .streamingPrimary,
                headline: "iPad 串流的是 Mac 主螢幕，不是獨立的副螢幕",
                guidance: [
                    "到主控台的「串流目標顯示器」改選副螢幕（延伸顯示器），iPad 才會顯示和 Mac 主螢幕不同的內容。",
                ]
            )
        }
        return WorkspaceAssessment(
            status: .extended(streamedName: streamed.name),
            headline: "延伸桌面就緒：Mac 與 iPad（\(streamed.name)）各自顯示不同內容",
            guidance: [
                "把視窗拖過螢幕邊界就能移到另一塊螢幕；也可以鎖定視窗後朝另一塊螢幕快揮，或從浮動面板選「送到另一個螢幕」。",
            ]
        )
    }
}
