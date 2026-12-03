import Foundation
import Testing
@testable import WandDoCore

/// 組出合法 AVCC：每個 NALU 前綴 4-byte 大端長度。
func makeAVCC(_ nals: [[UInt8]]) -> Data {
    var data = Data()
    for nal in nals {
        data.appendBigEndian(UInt32(nal.count))
        data.append(contentsOf: nal)
    }
    return data
}

let sampleParameterSets = H264ParameterSets(sps: Data([0x67, 0x64, 0x00, 0x1F, 0xAC, 0xD9]), pps: Data([0x68, 0xEB, 0xE3, 0xCB]))
let sampleKeyFrame = EncodedVideoFrame(ptsNanoseconds: 1_000_000_000, isKeyframe: true, avcc: makeAVCC([[0x65, 1, 2, 3, 4]]))
let samplePFrame = EncodedVideoFrame(ptsNanoseconds: 1_016_666_667, isKeyframe: false, avcc: makeAVCC([[0x41, 9, 8], [0x06, 1]]))

@Suite("SessionToken")
struct SessionTokenTests {
    @Test func randomTokensAre16BytesAndUnique() {
        let tokens = (0..<64).map { _ in SessionToken.random() }
        #expect(tokens.allSatisfy { $0.bytes.count == 16 })
        #expect(Set(tokens).count == 64)
    }

    @Test func rejectsWrongLength() {
        #expect(SessionToken(bytes: Data(count: 15)) == nil)
        #expect(SessionToken(bytes: Data(count: 17)) == nil)
        #expect(SessionToken(bytes: Data()) == nil)
    }

    @Test func matchesIsExact() throws {
        let a = SessionToken.random()
        #expect(a.matches(a))
        var flipped = a.bytes
        flipped[15] ^= 0x01   // 只差最後一個 bit
        #expect(!a.matches(try #require(SessionToken(bytes: flipped))))
    }

    @Test func codableUsesBase64AndValidatesLength() throws {
        let token = SessionToken.random()
        let json = try JSONEncoder().encode(["t": token])
        #expect(try JSONDecoder().decode([String: SessionToken].self, from: json)["t"] == token)

        let short = Data(#"{"t":"AAEC"}"#.utf8)   // 3 bytes
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([String: SessionToken].self, from: short) }
    }
}

@Suite("VideoPacket 線上格式")
struct VideoPacketTests {

    @Test func authLayout() throws {
        let token = try #require(SessionToken(bytes: Data((0..<16).map(UInt8.init))))
        let bytes = try VideoPacketCodec.encode(.auth(token))
        #expect(Array(bytes.prefix(5)) == [0x01, 0, 0, 0, 16])
        #expect(Array(bytes.dropFirst(5)) == Array(0..<16))
    }

    @Test func parameterSetsLayout() throws {
        let bytes = try VideoPacketCodec.encode(.parameterSets(sampleParameterSets))
        let spsLen = sampleParameterSets.sps.count, ppsLen = sampleParameterSets.pps.count
        #expect(bytes[0] == 0x02)
        #expect(Array(bytes[1...4]) == [0, 0, 0, UInt8(2 + spsLen + 2 + ppsLen)])
        #expect(Array(bytes[5...6]) == [0, UInt8(spsLen)])
        #expect(Data(bytes[7..<(7 + spsLen)]) == sampleParameterSets.sps)
        #expect(Array(bytes[(7 + spsLen)...(8 + spsLen)]) == [0, UInt8(ppsLen)])
    }

    @Test func frameLayoutHasPTSFlagsThenAVCC() throws {
        let bytes = try VideoPacketCodec.encode(.frame(sampleKeyFrame))
        #expect(bytes[0] == 0x03)
        let payload = Data(bytes.dropFirst(5))
        var pts: UInt64 = 0
        for b in payload.prefix(8) { pts = (pts << 8) | UInt64(b) }
        #expect(pts == 1_000_000_000)
        #expect(payload[8] == 0x01)                 // keyframe flag
        #expect(Data(payload.dropFirst(9)) == sampleKeyFrame.avcc)
        #expect(Data(try VideoPacketCodec.encode(.frame(samplePFrame)).dropFirst(5))[8] == 0x00)
    }

    @Test(arguments: [
        VideoPacket.auth(SessionToken.random()),
        .parameterSets(sampleParameterSets),
        .frame(sampleKeyFrame),
        .frame(samplePFrame),
    ])
    func roundTrip(packet: VideoPacket) throws {
        var decoder = VideoPacketDecoder()
        let out = try decoder.append(VideoPacketCodec.encode(packet))
        #expect(out == [packet])
    }

    @Test func decoderHandlesCoalescedAndByteWiseInput() throws {
        let packets: [VideoPacket] = [.parameterSets(sampleParameterSets), .frame(sampleKeyFrame), .frame(samplePFrame)]
        let stream = try packets.reduce(into: Data()) { $0.append(try VideoPacketCodec.encode($1)) }

        var whole = VideoPacketDecoder()
        let all = try whole.append(stream)
        #expect(all == packets)

        var bytewise = VideoPacketDecoder()
        var out: [VideoPacket] = []
        for b in stream { out += try bytewise.append(Data([b])) }
        #expect(out == packets)
    }

    @Test func decoderReusesStartIndexSafely() throws {
        // 以 Data 切片（startIndex != 0）餵入，確認不依賴 0 起點。
        let stream = try VideoPacketCodec.encode(.frame(sampleKeyFrame))
        let padded = Data([0xAA, 0xBB, 0xCC]) + stream
        var decoder = VideoPacketDecoder()
        let out = try decoder.append(padded.dropFirst(3))
        #expect(out == [.frame(sampleKeyFrame)])
    }

    @Test func rejectsInvalidHeaders() {
        var unknown = VideoPacketDecoder()
        #expect(throws: VideoPacketError.unknownType(0x7F)) { try unknown.append(Data([0x7F, 0, 0, 0, 1, 0])) }
        var zero = VideoPacketDecoder()
        #expect(throws: VideoPacketError.invalidLength(0)) { try zero.append(Data([0x03, 0, 0, 0, 0])) }
        var huge = VideoPacketDecoder()
        #expect(throws: VideoPacketError.self) { try huge.append(Data([0x03, 0xFF, 0xFF, 0xFF, 0xFF])) }
        #expect(throws: VideoPacketError.self) { try VideoPacketCodec.header(type: .frame, payloadLength: VideoPacketCodec.maxPayloadLength + 1) }
    }

    @Test func rejectsMalformedPayloads() {
        #expect(throws: VideoPacketError.self) { try VideoPacket(type: .auth, payload: Data(count: 15)) }
        #expect(throws: VideoPacketError.self) { try VideoPacket(type: .parameterSets, payload: Data([0, 5, 1, 2])) }        // 長度超出
        #expect(throws: VideoPacketError.self) { try VideoPacket(type: .parameterSets, payload: Data([0, 1, 0x67, 0, 0])) }   // PPS 長度 0
        #expect(throws: VideoPacketError.self) { try VideoPacket(type: .parameterSets, payload: Data([0, 1, 0x67, 0, 1, 0x68, 0xFF])) }  // 殘餘位元組
        #expect(throws: VideoPacketError.self) { try VideoPacket(type: .frame, payload: Data(count: 5)) }                     // 標頭不完整
        #expect(throws: VideoPacketError.self) { try VideoPacket(type: .frame, payload: Data(count: 9)) }                     // 沒有 AVCC
        var bad = Data(count: 9)
        bad.append(contentsOf: [0, 0, 0, 9, 0x65])   // 宣稱 9 bytes 實際 1 byte
        #expect(throws: VideoPacketError.self) { try VideoPacket(type: .frame, payload: bad) }
    }
}

@Suite("AVCC")
struct AVCCTests {
    @Test func splitsNALUnitsAndReadsType() throws {
        let avcc = makeAVCC([[0x65, 1, 2], [0x06, 7]])
        let nals = try #require(AVCC.nalUnits(in: avcc))
        #expect(nals.count == 2)
        #expect(AVCC.nalType(of: nals[0]) == 5)   // IDR
        #expect(AVCC.nalType(of: nals[1]) == 6)   // SEI
    }

    @Test func detectsInconsistentLengths() {
        #expect(!AVCC.isWellFormed(Data()))
        #expect(!AVCC.isWellFormed(Data([0, 0, 0, 5, 1, 2])))                 // 超出
        #expect(!AVCC.isWellFormed(makeAVCC([[1, 2]]) + Data([0, 0])))        // 殘餘
        #expect(!AVCC.isWellFormed(Data([0, 0, 0, 0])))                       // 長度 0
        #expect(AVCC.isWellFormed(makeAVCC([[0x41, 1]])))
    }
}

/// `#expect` 內不能直接呼叫 mutating 方法，用 class 包一層。
final class GateBox {
    private var gate: VideoBackpressureGate
    init(maxInFlight: Int = 3) { gate = VideoBackpressureGate(maxInFlight: maxInFlight) }
    var inFlight: Int { gate.inFlight }
    var waitingForKeyframe: Bool { gate.waitingForKeyframe }
    func submit(isKeyframe: Bool) -> VideoBackpressureGate.Decision { gate.submit(isKeyframe: isKeyframe) }
    func completed() { gate.completed() }
    func needsKeyframeRequest() -> Bool { gate.needsKeyframeRequest() }
}

@Suite("VideoBackpressureGate")
struct BackpressureTests {

    @Test func newConnectionWaitsForKeyframeAndRequestsOnce() {
        let gate = GateBox(maxInFlight: 3)
        #expect(gate.needsKeyframeRequest())
        #expect(!gate.needsKeyframeRequest())              // 只會要一次
        #expect(gate.submit(isKeyframe: false) == .drop)   // 等到 IDR 之前丟掉 P-frame
        #expect(gate.submit(isKeyframe: true) == .send)
        #expect(!gate.waitingForKeyframe)
        #expect(gate.submit(isKeyframe: false) == .send)
    }

    @Test func dropsWhenInFlightLimitReachedAndRecoversWithOneIDR() {
        let gate = GateBox(maxInFlight: 2)
        _ = gate.needsKeyframeRequest()
        #expect(gate.submit(isKeyframe: true) == .send)
        #expect(gate.submit(isKeyframe: false) == .send)
        #expect(gate.inFlight == 2)

        // 塞車：之後的幀被丟，且持續丟到下一個 IDR。
        #expect(gate.submit(isKeyframe: false) == .drop)
        #expect(gate.waitingForKeyframe)
        #expect(!gate.needsKeyframeRequest())              // in-flight 還沒排空，不要
        gate.completed()
        #expect(!gate.needsKeyframeRequest())              // 還有 1 幀在途
        #expect(gate.submit(isKeyframe: false) == .drop)   // 即使有空位，P-frame 仍不能送
        gate.completed()
        #expect(gate.needsKeyframeRequest())               // 完全排空 → 補發一次 IDR
        #expect(!gate.needsKeyframeRequest())
        #expect(gate.submit(isKeyframe: true) == .send)
        #expect(gate.submit(isKeyframe: false) == .send)
    }

    @Test func droppedKeyframeIsRequestedAgain() {
        let gate = GateBox(maxInFlight: 1)
        _ = gate.needsKeyframeRequest()
        #expect(gate.submit(isKeyframe: true) == .send)    // 佔滿
        gate.completed()
        #expect(gate.submit(isKeyframe: false) == .send)   // 佔滿
        #expect(gate.submit(isKeyframe: false) == .drop)   // 進入等待
        gate.completed()
        #expect(gate.needsKeyframeRequest())               // 第一次請求
        #expect(gate.submit(isKeyframe: true) == .send)    // IDR 送出，仍在途
        gate.completed()
        // 再一次塞車並且這次 IDR 本身被丟
        #expect(gate.submit(isKeyframe: false) == .send)
        #expect(gate.submit(isKeyframe: true) == .drop)    // IDR 在塞車時被丟
        gate.completed()
        #expect(gate.needsKeyframeRequest())               // 必須能再要一次，否則會卡死
    }

    @Test func completedNeverGoesNegative() {
        let gate = GateBox()
        gate.completed()
        #expect(gate.inFlight == 0)
    }
}
