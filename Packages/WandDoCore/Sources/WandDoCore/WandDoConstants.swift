import Foundation

public enum WandDoConstants {
    /// 控制協定版本。握手時雙方比對。
    public static let protocolVersion = 1

    /// Bonjour 服務類型。
    public static let bonjourServiceType = "_wanddo._tcp"

    /// 筆尖離開感應區後，光球與視窗外框開始淡出前的等待秒數。
    public static let overlayFadeDelay: TimeInterval = 1.0

    /// 淡出動畫秒數。
    public static let overlayFadeDuration: TimeInterval = 0.35
}
