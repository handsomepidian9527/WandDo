import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit
import WandDoCore

enum ScreenCaptureError: LocalizedError {
    case displayNotFound(DisplayID)

    var errorDescription: String? {
        switch self {
        case .displayNotFound(let id): "找不到要串流的顯示器（ID \(id)）"
        }
    }
}

/// 用 `SCStream` 擷取單一顯示器。
///
/// `SCContentFilter(display:excludingWindows: [])` 不排除任何視窗，
/// 所以 WandDoMac 自己的透明光球覆蓋層會一起出現在串流裡，iPad 不需要另外繪製。
final class ScreenCaptureSource: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    typealias FrameHandler = @Sendable (CVPixelBuffer, CMTime) -> Void
    typealias StopHandler = @Sendable (Error) -> Void

    private let queue: DispatchQueue
    private let onFrame: FrameHandler
    private let onUnexpectedStop: StopHandler
    private var stream: SCStream?
    private var isStopping = false

    /// - Parameter queue: 取樣回呼的序列佇列。管線的其他動作也要在這個佇列上，才不會彼此競爭。
    init(queue: DispatchQueue, onFrame: @escaping FrameHandler, onUnexpectedStop: @escaping StopHandler) {
        self.queue = queue
        self.onFrame = onFrame
        self.onUnexpectedStop = onUnexpectedStop
    }

    func start(displayID: DisplayID, width: Int, height: Int, fps: Int) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenCaptureError.displayNotFound(displayID)
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])

        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange   // NV12，直接餵編碼器，不需轉色
        config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = true
        config.queueDepth = 3          // 最小值；佇列越深延遲越高
        config.capturesAudio = false

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        isStopping = false
        self.stream = stream
        try await stream.startCapture()
    }

    /// 停止擷取。完成後系統的螢幕錄製指示燈會熄滅。
    func stop() async {
        isStopping = true
        guard let stream else { return }
        self.stream = nil
        try? await stream.stopCapture()
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }
        // 只處理有內容的完整幀；畫面沒變化時系統會回報 idle，沒有像素。
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let rawStatus = attachments.first?[.status] as? Int,
              SCFrameStatus(rawValue: rawStatus) == .complete,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
        else { return }
        onFrame(pixelBuffer, CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        guard !isStopping else { return }
        onUnexpectedStop(error)
    }
}
