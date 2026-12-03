import Foundation

/// 跨屏拋擲時的軌跡樣式。
public enum CastTrailStyle: String, Sendable, Codable, Equatable {
    /// 克制的流光弧線。
    case flowingArc
    /// 流光弧線加星塵粒子尾跡。
    case stardust
}

/// 主題色票。顏色皆為 sRGB。
public struct WandDoPalette: Sendable, Equatable {
    /// 漸層起點（光球內核、光環內圈）。
    public let accentStart: WandDoColor
    /// 漸層終點（光環外圈、拋擲弧線尾端）。
    public let accentEnd: WandDoColor
    /// 玻璃高光。
    public let highlight: WandDoColor
    /// 目標視窗發光邊框。
    public let windowBorder: WandDoColor
}

/// 依主題與系統「減少動態效果」設定決定的視覺行為。
public struct WandDoEffectStyle: Sendable, Equatable {
    /// 同心光環層數。
    public let concentricRingCount: Int
    /// 是否繪製星環（虛線魔法陣）。
    public let showsStarRing: Bool
    /// 星環旋轉一圈的秒數。nil 表示靜止。
    public let starRingRotationPeriod: TimeInterval?
    /// 拋擲軌跡樣式。
    public let castTrail: CastTrailStyle
    /// 是否產生星塵粒子。
    public var emitsStardust: Bool { castTrail == .stardust }
}

/// 兩套可即時切換的皮膚。raw value 同時是持久化與網路傳輸的格式。
public enum WandDoTheme: String, Sendable, Codable, CaseIterable, Equatable, Hashable {
    /// 微魔法深空（預設）。
    case arcaneDark
    /// 星辰奇幻。
    case starlightFantasy

    public static let `default`: WandDoTheme = .arcaneDark

    /// 給使用者看的名稱。
    public var displayName: String {
        switch self {
        case .arcaneDark: return "微魔法深空"
        case .starlightFantasy: return "星辰奇幻"
        }
    }

    public var palette: WandDoPalette {
        switch self {
        case .arcaneDark:
            return WandDoPalette(
                accentStart: WandDoColor(hex: 0x38BDF8),
                accentEnd: WandDoColor(hex: 0x8B5CF6),
                highlight: WandDoColor(hex: 0xE0F7FF),
                windowBorder: WandDoColor(hex: 0x38BDF8)
            )
        case .starlightFantasy:
            return WandDoPalette(
                accentStart: WandDoColor(hex: 0xFBBF24),
                accentEnd: WandDoColor(hex: 0xA855F7),
                highlight: WandDoColor(hex: 0xFDE68A),
                windowBorder: WandDoColor(hex: 0xFBBF24)
            )
        }
    }

    /// - Parameter reduceMotion: 系統「減少動態效果」是否開啟。
    ///   開啟時星環停止旋轉、不產生粒子，但保留靜態發光提示。
    public func effectStyle(reduceMotion: Bool) -> WandDoEffectStyle {
        switch self {
        case .arcaneDark:
            return WandDoEffectStyle(
                concentricRingCount: 2,
                showsStarRing: false,
                starRingRotationPeriod: nil,
                castTrail: .flowingArc
            )
        case .starlightFantasy:
            return WandDoEffectStyle(
                concentricRingCount: 2,
                showsStarRing: true,
                starRingRotationPeriod: reduceMotion ? nil : 18,
                castTrail: reduceMotion ? .flowingArc : .stardust
            )
        }
    }
}

// MARK: - 持久化

public extension WandDoTheme {
    static let userDefaultsKey = "wanddo.theme"

    /// 讀取已儲存主題。沒有儲存值或值無法辨識時回傳預設主題。
    static func load(from defaults: UserDefaults = .standard) -> WandDoTheme {
        defaults.string(forKey: userDefaultsKey).flatMap(WandDoTheme.init(rawValue:)) ?? .default
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.userDefaultsKey)
    }
}

// MARK: - 設定介面無障礙色票

/// 設定選單使用的深色表面與文字色。所有文字／背景組合皆 ≥ 4.5:1（WCAG AA），由單元測試驗證。
public enum WandDoSettingsColors {
    public static let background = WandDoColor(hex: 0x0F172A)
    public static let primaryText = WandDoColor(hex: 0xF8FAFC)
    public static let secondaryText = WandDoColor(hex: 0xCBD5E1)

    /// WCAG AA 一般文字門檻。
    public static let minimumTextContrast = 4.5
}
