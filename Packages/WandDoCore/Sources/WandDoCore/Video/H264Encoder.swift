import CoreMedia
import CoreVideo
import Foundation
import os
import VideoToolbox

public enum H264EncoderError: Error, Equatable {
    case sessionCreation(OSStatus)
    case propertyFailed(String, OSStatus)
    case encodeFailed(OSStatus)
}

/// 低延遲 H.264 硬體編碼器（VideoToolbox）。
///
/// - `RealTime = true`、`AllowFrameReordering = false`（零 B-frame）、High Profile、60 fps、GOP 60。
/// - 輸出直接是 AVCC（4-byte 長度前綴）。關鍵幀額外帶出 SPS/PPS。
/// - 可隨時要求下一幀強制輸出 IDR。
public final class H264Encoder: @unchecked Sendable {

    public struct Configuration: Sendable, Equatable {
        public var width: Int
        public var height: Int
        public var fps: Int = 60
        /// 關鍵幀間隔（幀數）。
        public var keyFrameInterval: Int = 60
        /// 平均位元率（bps）。預設依解析度與幀率估算。
        public var averageBitRate: Int

        public init(width: Int, height: Int, fps: Int = 60, keyFrameInterval: Int = 60, averageBitRate: Int? = nil) {
            self.width = width
            self.height = height
            self.fps = fps
            self.keyFrameInterval = keyFrameInterval
            // 約 0.08 bit/pixel/frame，限制在 4~40 Mbps；螢幕內容以 P-frame 為主，這個值足夠清晰。
            let estimated = Int(Double(width * height * fps) * 0.08)
            self.averageBitRate = averageBitRate ?? min(max(estimated, 4_000_000), 40_000_000)
        }
    }

    /// 編碼完成的一幀。`parameterSets` 只在關鍵幀提供。
    public typealias OutputHandler = @Sendable (EncodedVideoFrame, H264ParameterSets?) -> Void

    private let configuration: Configuration
    private let onOutput: OutputHandler
    private let state = OSAllocatedUnfairLock(initialState: State())
    private nonisolated(unsafe) var session: VTCompressionSession?

    private struct State {
        var forceNextKeyframe = false
        var invalidated = false
    }

    /// - Throws: 建立 session 或設定必要屬性失敗。
    public init(configuration: Configuration, onOutput: @escaping OutputHandler) throws {
        self.configuration = configuration
        self.onOutput = onOutput

        // 優先要求低延遲速率控制；不支援時退回一般模式。
        let lowLatency: [CFString: Any] = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true]
        var created = Self.createSession(configuration, spec: lowLatency)
        if created.session == nil { created = Self.createSession(configuration, spec: nil) }
        guard let session = created.session else { throw H264EncoderError.sessionCreation(created.status) }
        self.session = session

        try set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        try set(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel)
        try set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)   // 零 B-frame
        try set(kVTCompressionPropertyKey_ExpectedFrameRate, configuration.fps as CFNumber)
        try set(kVTCompressionPropertyKey_MaxKeyFrameInterval, configuration.keyFrameInterval as CFNumber)
        try set(kVTCompressionPropertyKey_AverageBitRate, configuration.averageBitRate as CFNumber)
        // 以下屬性有些編碼器不支援，失敗不影響功能。
        optional(kVTCompressionPropertyKey_MaxFrameDelayCount, 0 as CFNumber)
        optional(kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, kCFBooleanTrue)
        optional(kVTCompressionPropertyKey_DataRateLimits, [configuration.averageBitRate * 3 / 2 / 8, 1] as CFArray)
        // 與 iPad 端顯示用的 BT.709 一致。
        optional(kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2)
        optional(kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2)
        optional(kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2)

        VTCompressionSessionPrepareToEncodeFrames(session)
    }

    deinit { invalidate() }

    private static func createSession(_ c: Configuration, spec: [CFString: Any]?) -> (session: VTCompressionSession?, status: OSStatus) {
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(c.width), height: Int32(c.height),
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: spec as CFDictionary?,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil,
            compressionSessionOut: &session
        )
        return (status == noErr ? session : nil, status)
    }

    private func set(_ key: CFString, _ value: CFTypeRef) throws {
        guard let session else { return }
        let status = VTSessionSetProperty(session, key: key, value: value)
        if status != noErr { throw H264EncoderError.propertyFailed(key as String, status) }
    }

    private func optional(_ key: CFString, _ value: CFTypeRef) {
        guard let session else { return }
        _ = VTSessionSetProperty(session, key: key, value: value)
    }

    // MARK: 編碼

    /// 下一幀強制輸出 IDR。
    public func requestKeyframe() {
        state.withLock { $0.forceNextKeyframe = true }
    }

    /// 送入一幀。`presentationTime` 必須單調遞增。
    /// - Parameter forceKeyframe: 為 true，或之前呼叫過 `requestKeyframe()`，這一幀會是 IDR。
    public func encode(_ pixelBuffer: CVPixelBuffer, presentationTime: CMTime, forceKeyframe: Bool = false) throws {
        guard let session else { return }
        let force = state.withLock { s -> Bool in
            if s.invalidated { return false }
            let f = forceKeyframe || s.forceNextKeyframe
            s.forceNextKeyframe = false
            return f
        }
        let properties: CFDictionary? = force ? [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue!] as CFDictionary : nil

        let handler = onOutput
        let status = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: presentationTime,
            duration: CMTime(value: 1, timescale: CMTimeScale(configuration.fps)),
            frameProperties: properties,
            infoFlagsOut: nil
        ) { status, _, sampleBuffer in
            guard status == noErr, let sampleBuffer, CMSampleBufferDataIsReady(sampleBuffer) else { return }
            if let (frame, ps) = Self.extract(sampleBuffer) { handler(frame, ps) }
        }
        if status != noErr { throw H264EncoderError.encodeFailed(status) }
    }

    /// 等待所有已送入的幀輸出完畢。
    public func flush() {
        guard let session else { return }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
    }

    public func invalidate() {
        let alreadyInvalid = state.withLock { s -> Bool in
            defer { s.invalidated = true }
            return s.invalidated
        }
        guard !alreadyInvalid, let session else { return }
        VTCompressionSessionInvalidate(session)
        self.session = nil
    }

    // MARK: 取出 AVCC 與參數集

    private static func extract(_ sample: CMSampleBuffer) -> (EncodedVideoFrame, H264ParameterSets?)? {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return nil }
        let length = CMBlockBufferGetDataLength(block)
        guard length > 0 else { return nil }
        var avcc = Data(count: length)
        let copied = avcc.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
        }
        guard copied == noErr else { return nil }

        // 沒有 NotSync 標記 = 關鍵幀。
        var isKeyframe = true
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFDictionary.self)
            let key = Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque()
            if let raw = CFDictionaryGetValue(dict, key) {
                isKeyframe = !CFBooleanGetValue(unsafeBitCast(raw, to: CFBoolean.self))
            }
        }

        let pts = CMTimeConvertScale(CMSampleBufferGetPresentationTimeStamp(sample), timescale: 1_000_000_000, method: .default)
        let frame = EncodedVideoFrame(ptsNanoseconds: UInt64(max(pts.value, 0)), isKeyframe: isKeyframe, avcc: avcc)

        var parameterSets: H264ParameterSets?
        if isKeyframe, let description = CMSampleBufferGetFormatDescription(sample) {
            parameterSets = Self.parameterSets(from: description)
        }
        return (frame, parameterSets)
    }

    private static func parameterSets(from description: CMFormatDescription) -> H264ParameterSets? {
        func read(_ index: Int) -> (Data, Int32)? {
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            var count = 0
            var headerLength: Int32 = 0
            let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                description, parameterSetIndex: index, parameterSetPointerOut: &pointer,
                parameterSetSizeOut: &size, parameterSetCountOut: &count, nalUnitHeaderLengthOut: &headerLength
            )
            guard status == noErr, let pointer, size > 0 else { return nil }
            return (Data(bytes: pointer, count: size), headerLength)
        }
        guard let (sps, header) = read(0), let (pps, _) = read(1), header == Int32(AVCC.lengthPrefixSize) else { return nil }
        return H264ParameterSets(sps: sps, pps: pps)
    }
}
