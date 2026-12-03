import Foundation

public enum LengthPrefixError: Error, Equatable {
    /// 長度為 0 或超過上限。
    case invalidLength(Int)
}

/// 4-byte 大端序長度前綴。純邏輯，不依賴 Network.framework，方便單元測試。
public enum LengthPrefixCodec {
    public static let headerSize = 4
    /// 單則訊息上限（8 MiB）。超過視為資料損毀或惡意輸入，直接中斷連線。
    public static let maxPayloadLength = 8 * 1024 * 1024

    public static func header(forPayloadLength length: Int) throws -> Data {
        guard length > 0, length <= maxPayloadLength else { throw LengthPrefixError.invalidLength(length) }
        var big = UInt32(length).bigEndian
        return Data(bytes: &big, count: headerSize)
    }

    public static func encode(_ payload: Data) throws -> Data {
        var framed = try header(forPayloadLength: payload.count)
        framed.append(payload)
        return framed
    }

    /// 解析 `headerSize` 個位元組的長度。
    public static func decodeLength(from header: UnsafeRawBufferPointer) throws -> Int {
        guard header.count >= headerSize else { throw LengthPrefixError.invalidLength(0) }
        let value = header.loadUnaligned(as: UInt32.self).bigEndian
        let length = Int(value)
        guard length > 0, length <= maxPayloadLength else { throw LengthPrefixError.invalidLength(length) }
        return length
    }
}

/// 串流式解碼器：餵入任意切分的位元組，吐出完整的 payload。
public struct LengthPrefixDecoder: Sendable {
    private var buffer = Data()

    public init() {}

    /// - Throws: 長度不合法時拋出；呼叫端應中斷連線。
    public mutating func append(_ data: Data) throws -> [Data] {
        buffer.append(data)
        var messages: [Data] = []
        while buffer.count >= LengthPrefixCodec.headerSize {
            let length = try buffer.withUnsafeBytes {
                try LengthPrefixCodec.decodeLength(from: $0)
            }
            let total = LengthPrefixCodec.headerSize + length
            guard buffer.count >= total else { break }
            let start = buffer.startIndex + LengthPrefixCodec.headerSize
            messages.append(Data(buffer[start..<(buffer.startIndex + total)]))
            buffer = Data(buffer.dropFirst(total))  // 重新建立以重置 startIndex
        }
        return messages
    }
}
