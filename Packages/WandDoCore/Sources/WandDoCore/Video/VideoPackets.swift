import Foundation

// Video Channel 線上格式
//
//   [type: UInt8][length: UInt32 大端][payload: length bytes]
//
//   0x01 auth           payload = sessionToken（16 bytes）
//   0x02 parameterSets  payload = [spsLen: UInt16 BE][SPS][ppsLen: UInt16 BE][PPS]   （raw NAL，無 start code）
//   0x03 frame          payload = [ptsNanoseconds: UInt64 BE][flags: UInt8][AVCC]
//                       flags bit0 = keyframe。AVCC = 每個 NALU 前綴 4-byte 大端長度（Apple 原生格式）

public enum VideoPacketType: UInt8, Sendable, Equatable, CaseIterable {
    case auth = 0x01
    case parameterSets = 0x02
    case frame = 0x03
}

public enum VideoPacketError: Error, Equatable {
    case unknownType(UInt8)
    case invalidLength(Int)
    case malformedPayload(String)
}

/// H.264 SPS/PPS（raw bytes，不含 start code 或長度前綴）。
public struct H264ParameterSets: Sendable, Equatable {
    public var sps: Data
    public var pps: Data

    public init(sps: Data, pps: Data) {
        self.sps = sps
        self.pps = pps
    }
}

public struct EncodedVideoFrame: Sendable, Equatable {
    /// 呈現時間（奈秒）。單調遞增。
    public var ptsNanoseconds: UInt64
    public var isKeyframe: Bool
    /// AVCC：每個 NALU 前綴 4-byte 大端長度。
    public var avcc: Data

    public init(ptsNanoseconds: UInt64, isKeyframe: Bool, avcc: Data) {
        self.ptsNanoseconds = ptsNanoseconds
        self.isKeyframe = isKeyframe
        self.avcc = avcc
    }
}

public enum VideoPacket: Sendable, Equatable {
    case auth(SessionToken)
    case parameterSets(H264ParameterSets)
    case frame(EncodedVideoFrame)

    public var type: VideoPacketType {
        switch self {
        case .auth: return .auth
        case .parameterSets: return .parameterSets
        case .frame: return .frame
        }
    }

    // MARK: payload 編碼

    public func payload() -> Data {
        switch self {
        case .auth(let token):
            return token.bytes

        case .parameterSets(let ps):
            var data = Data(capacity: 4 + ps.sps.count + ps.pps.count)
            data.appendBigEndian(UInt16(clamping: ps.sps.count))
            data.append(ps.sps)
            data.appendBigEndian(UInt16(clamping: ps.pps.count))
            data.append(ps.pps)
            return data

        case .frame(let frame):
            var data = Data(capacity: 9 + frame.avcc.count)
            data.appendBigEndian(frame.ptsNanoseconds)
            data.append(frame.isKeyframe ? 0x01 : 0x00)
            data.append(frame.avcc)
            return data
        }
    }

    // MARK: payload 解碼

    public init(type: VideoPacketType, payload: Data) throws {
        let p = Data(payload)   // 重置 startIndex
        switch type {
        case .auth:
            guard let token = SessionToken(bytes: p) else {
                throw VideoPacketError.malformedPayload("auth 必須是 \(SessionToken.length) bytes")
            }
            self = .auth(token)

        case .parameterSets:
            var reader = ByteReader(p)
            guard let spsLen = reader.readUInt16(), spsLen > 0, let sps = reader.readData(Int(spsLen)),
                  let ppsLen = reader.readUInt16(), ppsLen > 0, let pps = reader.readData(Int(ppsLen)),
                  reader.isAtEnd
            else { throw VideoPacketError.malformedPayload("parameterSets 格式錯誤") }
            self = .parameterSets(H264ParameterSets(sps: sps, pps: pps))

        case .frame:
            var reader = ByteReader(p)
            guard let pts = reader.readUInt64(), let flags = reader.readUInt8() else {
                throw VideoPacketError.malformedPayload("frame 標頭不完整")
            }
            let avcc = reader.readRemaining()
            guard !avcc.isEmpty, AVCC.isWellFormed(avcc) else {
                throw VideoPacketError.malformedPayload("frame 的 AVCC 長度前綴不一致")
            }
            self = .frame(EncodedVideoFrame(ptsNanoseconds: pts, isKeyframe: flags & 0x01 != 0, avcc: avcc))
        }
    }
}

// MARK: - 位元組封裝（類型 + 長度）

public enum VideoPacketCodec {
    public static let headerSize = 5
    /// 單一封包 payload 上限（16 MiB）。
    public static let maxPayloadLength = 16 * 1024 * 1024

    public static func header(type: VideoPacketType, payloadLength: Int) throws -> Data {
        guard payloadLength > 0, payloadLength <= maxPayloadLength else { throw VideoPacketError.invalidLength(payloadLength) }
        var data = Data(capacity: headerSize)
        data.append(type.rawValue)
        data.appendBigEndian(UInt32(payloadLength))
        return data
    }

    /// 解析標頭：`(type, payloadLength)`。
    public static func parseHeader(_ buffer: UnsafeRawBufferPointer) throws -> (VideoPacketType, Int) {
        guard buffer.count >= headerSize else { throw VideoPacketError.invalidLength(buffer.count) }
        let raw = buffer.load(as: UInt8.self)
        guard let type = VideoPacketType(rawValue: raw) else { throw VideoPacketError.unknownType(raw) }
        let length = Int(buffer.loadUnaligned(fromByteOffset: 1, as: UInt32.self).bigEndian)
        guard length > 0, length <= maxPayloadLength else { throw VideoPacketError.invalidLength(length) }
        return (type, length)
    }

    /// 整包（標頭 + payload）。給不經 `NWProtocolFramer` 的場合與測試使用。
    public static func encode(_ packet: VideoPacket) throws -> Data {
        let payload = packet.payload()
        var data = try header(type: packet.type, payloadLength: payload.count)
        data.append(payload)
        return data
    }
}

/// 串流式解碼器：餵入任意切分的位元組，吐出完整封包。
public struct VideoPacketDecoder: Sendable {
    private var buffer = Data()

    public init() {}

    public mutating func append(_ data: Data) throws -> [VideoPacket] {
        buffer.append(data)
        var packets: [VideoPacket] = []
        while buffer.count >= VideoPacketCodec.headerSize {
            let (type, length) = try buffer.withUnsafeBytes { try VideoPacketCodec.parseHeader($0) }
            let total = VideoPacketCodec.headerSize + length
            guard buffer.count >= total else { break }
            let payload = buffer.subdata(in: (buffer.startIndex + VideoPacketCodec.headerSize)..<(buffer.startIndex + total))
            packets.append(try VideoPacket(type: type, payload: payload))
            buffer = Data(buffer.dropFirst(total))
        }
        return packets
    }
}

// MARK: - AVCC 工具

public enum AVCC {
    /// 每個 NALU 前的長度前綴位元組數（固定 4）。
    public static let lengthPrefixSize = 4

    /// 逐一走訪長度前綴，確認剛好用完、沒有超出或殘餘。
    public static func isWellFormed(_ data: Data) -> Bool {
        nalUnits(in: data) != nil
    }

    /// 切出每個 NALU（不含長度前綴）。格式不一致回傳 nil。
    public static func nalUnits(in data: Data) -> [Data]? {
        var units: [Data] = []
        var reader = ByteReader(Data(data))
        while !reader.isAtEnd {
            guard let length = reader.readUInt32(), length > 0, let nal = reader.readData(Int(length)) else { return nil }
            units.append(nal)
        }
        return units.isEmpty ? nil : units
    }

    /// NAL unit type（低 5 bits）。5 = IDR slice。
    public static func nalType(of nal: Data) -> UInt8? {
        nal.first.map { $0 & 0x1F }
    }
}

// MARK: - 內部工具

extension Data {
    mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        var big = value.bigEndian
        Swift.withUnsafeBytes(of: &big) { append(contentsOf: $0) }
    }
}

struct ByteReader {
    private let data: Data
    private var offset = 0

    init(_ data: Data) { self.data = data }

    var isAtEnd: Bool { offset >= data.count }

    mutating func readUInt8() -> UInt8? {
        guard offset + 1 <= data.count else { return nil }
        defer { offset += 1 }
        return data[data.startIndex + offset]
    }

    mutating func readUInt16() -> UInt16? { readInteger() }
    mutating func readUInt32() -> UInt32? { readInteger() }
    mutating func readUInt64() -> UInt64? { readInteger() }

    private mutating func readInteger<T: FixedWidthInteger>() -> T? {
        let size = MemoryLayout<T>.size
        guard offset + size <= data.count else { return nil }
        var value: T = 0
        for i in 0..<size { value = (value << 8) | T(truncatingIfNeeded: data[data.startIndex + offset + i]) }
        offset += size
        return value
    }

    mutating func readData(_ count: Int) -> Data? {
        guard count >= 0, offset + count <= data.count else { return nil }
        let start = data.startIndex + offset
        offset += count
        return data.subdata(in: start..<(start + count))
    }

    mutating func readRemaining() -> Data {
        let start = data.startIndex + offset
        offset = data.count
        return data.subdata(in: start..<data.endIndex)
    }
}
