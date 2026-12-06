import Foundation
import Security
import WandDoCore

/// 已註冊人臉特徵只存在 macOS Keychain。不寫入 UserDefaults 或任何檔案，也不保存照片。
/// 項目只在這台 Mac、解鎖狀態下可讀（`WhenUnlockedThisDeviceOnly`），不同步到 iCloud。
struct KeychainFaceTemplateStore: FaceTemplateStoring {
    struct KeychainError: Error, LocalizedError {
        var status: OSStatus
        var errorDescription: String? {
            (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain 錯誤（\(status)）"
        }
    }

    let service: String
    let account = "owner-face-feature-prints"

    init(service: String = (Bundle.main.bundleIdentifier ?? "wanddo") + ".face") {
        self.service = service
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    func load() throws -> [Data] {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        return try FaceTemplateCodec.decode(data)
    }

    func save(_ templates: [Data]) throws {
        let data = try FaceTemplateCodec.encode(templates)
        try deleteAll()
        var query = baseQuery
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func deleteAll() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}
