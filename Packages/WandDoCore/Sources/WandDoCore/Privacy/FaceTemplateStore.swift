import Foundation

/// 已註冊人臉特徵的儲存介面。
///
/// 正式實作（Mac App）只能把資料放進 macOS Keychain；不可寫入 `UserDefaults` 或任何檔案。
/// 儲存的是 `VNFeaturePrintObservation` 封存後的位元組（特徵向量），**不是照片**。
public protocol FaceTemplateStoring: Sendable {
    func load() throws -> [Data]
    func save(_ templates: [Data]) throws
    /// 一鍵永久清除。
    func deleteAll() throws
}

/// 多筆樣本 ↔ 單一位元組（存進 Keychain 的一個項目）。
public enum FaceTemplateCodec {
    public static func encode(_ templates: [Data]) throws -> Data {
        try PropertyListEncoder().encode(templates)
    }

    public static func decode(_ data: Data) throws -> [Data] {
        try PropertyListDecoder().decode([Data].self, from: data)
    }
}

/// 測試與預覽用的記憶體實作。
public final class InMemoryFaceTemplateStore: FaceTemplateStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Data?

    public init() {}

    public func load() throws -> [Data] {
        try lock.withLock { try stored.map(FaceTemplateCodec.decode) ?? [] }
    }

    public func save(_ templates: [Data]) throws {
        let data = try FaceTemplateCodec.encode(templates)
        lock.withLock { stored = data }
    }

    public func deleteAll() throws {
        lock.withLock { stored = nil }
    }
}
