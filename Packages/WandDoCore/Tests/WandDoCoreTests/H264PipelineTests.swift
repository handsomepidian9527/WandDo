import CoreMedia
import CoreVideo
import Foundation
import Testing
import VideoToolbox
@testable import WandDoCore

/// 收集編碼輸出。
final class FrameCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(frame: EncodedVideoFrame, parameterSets: H264ParameterSets?)] = []
    func add(_ f: EncodedVideoFrame, _ ps: H264ParameterSets?) { lock.withLock { items.append((f, ps)) } }
    var all: [(frame: EncodedVideoFrame, parameterSets: H264ParameterSets?)] { lock.withLock { items } }
}

private func makePixelBuffer(width: Int, height: Int, shift: Int) throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()]
    let status = CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &buffer)
    let pb = try #require(status == kCVReturnSuccess ? buffer : nil)
    CVPixelBufferLockBaseAddress(pb, [])
    defer { CVPixelBufferUnlockBaseAddress(pb, []) }
    let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(pb)
    for y in 0..<height {
        for x in 0..<width {
            let o = y * stride + x * 4
            base[o] = UInt8(truncatingIfNeeded: x + shift * 6)       // B
            base[o + 1] = UInt8(truncatingIfNeeded: y * 2 + shift)   // G
            base[o + 2] = UInt8(truncatingIfNeeded: (x ^ y) + shift) // R
            base[o + 3] = 255
        }
    }
    return pb
}

@Suite("H264 編碼 → 封包 → 解碼", .serialized)
struct H264PipelineTests {
    private let width = 640, height = 360

    private func encode(frames: Int, forceAt: Set<Int> = [], requestAt: Int? = nil) throws -> [(frame: EncodedVideoFrame, parameterSets: H264ParameterSets?)] {
        let collector = FrameCollector()
        let encoder = try H264Encoder(configuration: .init(width: width, height: height)) { collector.add($0, $1) }
        defer { encoder.invalidate() }
        for i in 0..<frames {
            if i == requestAt { encoder.requestKeyframe() }
            try encoder.encode(
                makePixelBuffer(width: width, height: height, shift: i),
                presentationTime: CMTime(value: CMTimeValue(i), timescale: 60),
                forceKeyframe: forceAt.contains(i)
            )
        }
        encoder.flush()
        return collector.all
    }

    @Test func firstFrameIsIDRWithParameterSetsAndHighProfile() throws {
        let out = try encode(frames: 20)
        #expect(out.count == 20)

        let first = try #require(out.first)
        #expect(first.frame.isKeyframe)
        let ps = try #require(first.parameterSets)
        #expect(ps.sps.first.map { $0 & 0x1F } == 7)       // SPS NAL
        #expect(ps.pps.first.map { $0 & 0x1F } == 8)       // PPS NAL
        #expect(ps.sps[1] == 100)                          // profile_idc 100 = High

        let nals = try #require(AVCC.nalUnits(in: first.frame.avcc))
        #expect(nals.contains { AVCC.nalType(of: $0) == 5 })   // 含 IDR slice
    }

    @Test func noBFramesAndPTSMonotonic() throws {
        let out = try encode(frames: 30)
        let pts = out.map(\.frame.ptsNanoseconds)
        #expect(pts == pts.sorted())                       // 輸出順序 = 顯示順序 → 沒有重排
        #expect(Set(pts).count == pts.count)
        #expect(pts.first == 0)
        // 每個 slice 的 nal_ref_idc 與型別：沒有 B-slice 的直接證據是輸出順序不變；這裡再確認非關鍵幀都不含 IDR。
        for item in out where !item.frame.isKeyframe {
            let nals = try #require(AVCC.nalUnits(in: item.frame.avcc))
            #expect(!nals.contains { AVCC.nalType(of: $0) == 5 })
            #expect(item.parameterSets == nil)
        }
    }

    @Test func forceKeyframeAndRequestKeyframeProduceIDR() throws {
        let out = try encode(frames: 30, forceAt: [10], requestAt: 20)
        #expect(out[10].frame.isKeyframe)
        #expect(out[10].parameterSets != nil)
        #expect(out[20].frame.isKeyframe)
        #expect(out[20].parameterSets != nil)
        #expect(!out[5].frame.isKeyframe && !out[15].frame.isKeyframe)
        // requestKeyframe 只影響一幀
        #expect(!out[21].frame.isKeyframe)
    }

    @Test func periodicKeyframeFollowsMaxKeyFrameInterval() throws {
        let collector = FrameCollector()
        let encoder = try H264Encoder(configuration: .init(width: width, height: height, keyFrameInterval: 15)) { collector.add($0, $1) }
        defer { encoder.invalidate() }
        for i in 0..<50 {
            try encoder.encode(makePixelBuffer(width: width, height: height, shift: i), presentationTime: CMTime(value: CMTimeValue(i), timescale: 60))
        }
        encoder.flush()
        let keyIndexes = collector.all.enumerated().filter(\.element.frame.isKeyframe).map(\.offset)
        #expect(keyIndexes.first == 0)
        #expect(keyIndexes.count >= 3)                                     // 50 幀、間隔 15 → 至少 0/15/30/45 附近
        #expect(zip(keyIndexes, keyIndexes.dropFirst()).allSatisfy { $1 - $0 <= 16 })
    }

    @Test func packetRoundTripThenHardwareDecodeAllFrames() throws {
        let out = try encode(frames: 30, forceAt: [15])

        // 編碼輸出 → 線上位元組 → 解碼器 → 與原始相同
        var wire = Data()
        for item in out {
            if let ps = item.parameterSets { wire.append(try VideoPacketCodec.encode(.parameterSets(ps))) }
            wire.append(try VideoPacketCodec.encode(.frame(item.frame)))
        }
        var decoder = VideoPacketDecoder()
        let packets = try decoder.append(wire)
        #expect(packets.count == out.count + out.filter { $0.parameterSets != nil }.count)

        // 依序還原成 CMSampleBuffer 並交給 VTDecompressionSession
        var formatDescription: CMVideoFormatDescription?
        var session: VTDecompressionSession?
        let results = DecodeResults()
        var decoded = 0

        for packet in packets {
            switch packet {
            case .parameterSets(let ps):
                let fd = try H264SampleBufferFactory.formatDescription(from: ps)
                // 解析度與設定一致
                let dims = CMVideoFormatDescriptionGetDimensions(fd)
                #expect(Int(dims.width) == width && Int(dims.height) == height)
                if session == nil {
                    #expect(VTDecompressionSessionCreate(allocator: nil, formatDescription: fd, decoderSpecification: nil,
                                                         imageBufferAttributes: nil, outputCallback: nil,
                                                         decompressionSessionOut: &session) == noErr)
                }
                formatDescription = fd
            case .frame(let frame):
                let fd = try #require(formatDescription)
                let sample = try H264SampleBufferFactory.sampleBuffer(from: frame, formatDescription: fd)
                let ptsNs = CMTimeConvertScale(CMSampleBufferGetPresentationTimeStamp(sample), timescale: 1_000_000_000, method: .default).value
                #expect(UInt64(ptsNs) == frame.ptsNanoseconds)
                let session = try #require(session)
                let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
                    results.record(status: status, image: image)
                }
                #expect(status == noErr)
                decoded += 1
            case .auth:
                Issue.record("不應出現 auth 封包")
            }
        }
        if let session { VTDecompressionSessionWaitForAsynchronousFrames(session); VTDecompressionSessionInvalidate(session) }

        #expect(decoded == 30)
        #expect(results.okCount == 30)
        #expect(results.failures.isEmpty)
        #expect(results.sizes.allSatisfy { $0 == CGSize(width: width, height: height) })
    }

    @Test func midStreamJoinNeedsOnlyTheLatestKeyframeAndParameterSets() throws {
        // iPad 中途連入：從第二個 IDR（含 SPS/PPS）開始解碼也要成功。
        let out = try encode(frames: 30, forceAt: [15])
        let tail = Array(out[15...])
        let ps = try #require(tail.first?.parameterSets)
        let fd = try H264SampleBufferFactory.formatDescription(from: ps)
        var session: VTDecompressionSession?
        #expect(VTDecompressionSessionCreate(allocator: nil, formatDescription: fd, decoderSpecification: nil, imageBufferAttributes: nil,
                                             outputCallback: nil, decompressionSessionOut: &session) == noErr)
        let results = DecodeResults()
        for item in tail {
            let sample = try H264SampleBufferFactory.sampleBuffer(from: item.frame, formatDescription: fd)
            _ = VTDecompressionSessionDecodeFrame(try #require(session), sampleBuffer: sample, flags: [], infoFlagsOut: nil) { s, _, img, _, _ in
                results.record(status: s, image: img)
            }
        }
        VTDecompressionSessionWaitForAsynchronousFrames(try #require(session))
        #expect(results.okCount == tail.count)
    }

    @Test func sampleBufferAttachmentsMarkSyncAndImmediateDisplay() throws {
        let out = try encode(frames: 3)
        let fd = try H264SampleBufferFactory.formatDescription(from: try #require(out[0].parameterSets))
        for item in out {
            let sample = try H264SampleBufferFactory.sampleBuffer(from: item.frame, formatDescription: fd)
            let array = try #require(CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false))
            let dict = try #require((array as? [[CFString: Any]])?.first)
            #expect(dict[kCMSampleAttachmentKey_DisplayImmediately] as? Bool == true)
            #expect((dict[kCMSampleAttachmentKey_NotSync] as? Bool ?? false) == !item.frame.isKeyframe)
        }
    }

    @Test func invalidParameterSetsAreRejected() {
        #expect(throws: H264DecodeError.self) {
            try H264SampleBufferFactory.formatDescription(from: H264ParameterSets(sps: Data([1, 2, 3]), pps: Data([4, 5])))
        }
    }
}

final class DecodeResults: @unchecked Sendable {
    private let lock = NSLock()
    private var _ok = 0
    private var _failures: [OSStatus] = []
    private var _sizes: [CGSize] = []
    func record(status: OSStatus, image: CVImageBuffer?) {
        lock.withLock {
            if status == noErr, let image {
                _ok += 1
                _sizes.append(CGSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image)))
            } else {
                _failures.append(status)
            }
        }
    }
    var okCount: Int { lock.withLock { _ok } }
    var failures: [OSStatus] { lock.withLock { _failures } }
    var sizes: [CGSize] { lock.withLock { _sizes } }
}
