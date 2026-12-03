import CoreMedia
import Foundation

public enum H264DecodeError: Error, Equatable {
    case formatDescription(OSStatus)
    case blockBuffer(OSStatus)
    case sampleBuffer(OSStatus)
}

/// 把線上封包還原成可餵給 `AVSampleBufferDisplayLayer` / `VTDecompressionSession` 的 CoreMedia 物件。
/// 放在 Core 是為了 Phase 4 的 iPad 端直接使用，並讓這段邏輯能在 Mac 上用單元測試驗證。
public enum H264SampleBufferFactory {

    /// 由 SPS/PPS 建立 `CMVideoFormatDescription`（NALU 長度前綴固定 4 bytes）。
    public static func formatDescription(from parameterSets: H264ParameterSets) throws -> CMVideoFormatDescription {
        let sps = Array(parameterSets.sps)
        let pps = Array(parameterSets.pps)
        var description: CMFormatDescription?
        let status: OSStatus = sps.withUnsafeBufferPointer { spsBuffer in
            pps.withUnsafeBufferPointer { ppsBuffer in
                let pointers = [spsBuffer.baseAddress!, ppsBuffer.baseAddress!]
                let sizes = [sps.count, pps.count]
                return pointers.withUnsafeBufferPointer { p in
                    sizes.withUnsafeBufferPointer { s in
                        CMVideoFormatDescriptionCreateFromH264ParameterSets(
                            allocator: kCFAllocatorDefault,
                            parameterSetCount: 2,
                            parameterSetPointers: p.baseAddress!,
                            parameterSetSizes: s.baseAddress!,
                            nalUnitHeaderLength: Int32(AVCC.lengthPrefixSize),
                            formatDescriptionOut: &description
                        )
                    }
                }
            }
        }
        guard status == noErr, let description else { throw H264DecodeError.formatDescription(status) }
        return description
    }

    /// 把一幀 AVCC 資料包成 `CMSampleBuffer`。
    /// 設定 `DisplayImmediately`，顯示時不等時間戳，維持最低延遲。
    public static func sampleBuffer(from frame: EncodedVideoFrame, formatDescription: CMVideoFormatDescription) throws -> CMSampleBuffer {
        let length = frame.avcc.count
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: length,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
            offsetToData: 0, dataLength: length, flags: 0, blockBufferOut: &block
        )
        guard status == noErr, let block else { throw H264DecodeError.blockBuffer(status) }

        status = frame.avcc.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: length)
        }
        guard status == noErr else { throw H264DecodeError.blockBuffer(status) }

        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: CMTime(value: CMTimeValue(frame.ptsNanoseconds), timescale: 1_000_000_000),
            decodeTimeStamp: .invalid
        )
        var size = length
        var sample: CMSampleBuffer?
        status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: formatDescription,
            sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample
        )
        guard status == noErr, let sample else { throw H264DecodeError.sampleBuffer(status) }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            if !frame.isKeyframe {
                CFDictionarySetValue(dict,
                    Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                    Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            }
        }
        return sample
    }
}
