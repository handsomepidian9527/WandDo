import Foundation

/// iPad 專屬的 `clientId`。第一次啟動時產生並存進 `UserDefaults`，之後固定不變；
/// Mac 端用它辨識「已信任的裝置」（Trust-on-First-Use）。
enum ClientIdentity {
    static let key = "wanddo.clientId"

    static func clientId(defaults: UserDefaults = .standard) -> UUID {
        if let text = defaults.string(forKey: key), let id = UUID(uuidString: text) { return id }
        let id = UUID()
        defaults.set(id.uuidString, forKey: key)
        return id
    }
}
