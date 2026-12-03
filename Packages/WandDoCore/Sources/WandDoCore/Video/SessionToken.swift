import Foundation
import Security

/// 單次使用的 16-byte 隨機憑證。Video 連線的第一個封包必須帶它。
public struct SessionToken: Sendable, Equatable, Hashable, Codable {
    public static let length = 16

    public let bytes: Data

    /// 長度必須剛好 16 bytes。
    public init?(bytes: Data) {
        guard bytes.count == Self.length else { return nil }
        self.bytes = Data(bytes)   // 重新建立，確保 startIndex 為 0
    }

    /// 以 `SecRandomCopyBytes` 產生。
    public static func random() -> SessionToken {
        var data = Data(count: length)
        let status = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, length, $0.baseAddress!) }
        precondition(status == errSecSuccess, "系統亂數產生失敗")
        return SessionToken(bytes: data)!
    }

    /// 常數時間比對，避免從回應時間推測憑證內容。
    public func matches(_ other: SessionToken) -> Bool {
        var difference: UInt8 = 0
        for i in 0..<Self.length {
            difference |= bytes[bytes.startIndex + i] ^ other.bytes[other.bytes.startIndex + i]
        }
        return difference == 0
    }

    public init(from decoder: Decoder) throws {
        let data = try decoder.singleValueContainer().decode(Data.self)
        guard let token = SessionToken(bytes: data) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "sessionToken 必須是 16 bytes"))
        }
        self = token
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(bytes)   // base64
    }
}
