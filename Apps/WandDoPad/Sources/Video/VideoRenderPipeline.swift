import AVFoundation
import CoreMedia
import Foundation
import WandDoCore

/// 收到的 Video 封包 → `AVSampleBufferDisplayLayer`（硬體解碼、零延遲顯示）。
///
/// 所有處理在內部序列佇列上。`AVSampleBufferDisplayLayer` 的 enqueue / flush 可以在背景佇列呼叫，
/// 所以這裡持有圖層的弱參照；圖層本身的建立與版面仍在主執行緒。
final class VideoRenderPipeline: @unchecked Sendable {
    private let queue = DispatchQueue(label: "wanddo.pad.render", qos: .userInteractive)

    /// 由主執行緒從圖層取得後交給管線；`enqueue` / `flush` 本來就是設計給背景佇列呼叫的。
    private struct RendererBox: @unchecked Sendable { let renderer: AVSampleBufferVideoRenderer }
    private var renderer: AVSampleBufferVideoRenderer?
    private var formatDescription: CMVideoFormatDescription?
    private var currentParameterSets: H264ParameterSets?
    private var needsKeyframe = true
    private var framesSinceReport = 0
    private var lastReport = Date()
    private var reportedFirstFrame = false

    /// 每秒回報一次：實際渲染 FPS 與影像尺寸。
    var onStats: (@Sendable (_ fps: Int, _ size: CGSize?) -> Void)?
    /// 收到第一個可顯示的畫面。
    var onFirstFrame: (@Sendable () -> Void)?
    /// 需要 Mac 補發 IDR（渲染器壞掉、剛 flush 過、或中途加入）。
    var onNeedKeyframe: (@Sendable () -> Void)?

    // MARK: 主執行緒

    @MainActor
    func attach(_ layer: AVSampleBufferDisplayLayer) {
        let box = RendererBox(renderer: layer.sampleBufferRenderer)
        queue.async { self.renderer = box.renderer }
    }

    // MARK: 任意執行緒

    func handle(_ packet: VideoPacket) {
        queue.async { self.process(packet) }
    }

    /// 清掉渲染器內已排隊的畫面，並要求下一個 IDR。回到前景時使用。
    func flush() {
        queue.async {
            self.renderer?.flush()
            self.needsKeyframe = true
            self.onNeedKeyframe?()
        }
    }

    /// 開始新的串流（新的 Video 連線）。
    func reset() {
        queue.async {
            self.renderer?.flush(removingDisplayedImage: true, completionHandler: nil)
            self.formatDescription = nil
            self.currentParameterSets = nil
            self.needsKeyframe = true
            self.framesSinceReport = 0
            self.reportedFirstFrame = false
            self.lastReport = Date()
            self.onStats?(0, nil)
        }
    }

    // MARK: 佇列內

    private func process(_ packet: VideoPacket) {
        switch packet {
        case .auth:
            break   // 只有 Pad → Mac 方向會用到

        case .parameterSets(let ps):
            // 內容沒變就不重建，避免每個 IDR 都重設解碼器。
            guard ps != currentParameterSets else { return }
            guard let description = try? H264SampleBufferFactory.formatDescription(from: ps) else { return }
            currentParameterSets = ps
            formatDescription = description
            let dims = CMVideoFormatDescriptionGetDimensions(description)
            onStats?(0, CGSize(width: Int(dims.width), height: Int(dims.height)))

        case .frame(let frame):
            guard let formatDescription, let renderer else { return }
            if needsKeyframe && !frame.isKeyframe { return }
            guard let sample = try? H264SampleBufferFactory.sampleBuffer(from: frame, formatDescription: formatDescription) else { return }

            if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
                // 渲染器出錯（例如系統回收解碼器）：flush 後重新對齊到下一個 IDR，避免黑屏。
                renderer.flush()
                needsKeyframe = true
                onNeedKeyframe?()
                if !frame.isKeyframe { return }
            }
            if frame.isKeyframe { needsKeyframe = false }
            renderer.enqueue(sample)

            if !reportedFirstFrame {
                reportedFirstFrame = true
                onFirstFrame?()
            }
            framesSinceReport += 1
            let now = Date()
            let elapsed = now.timeIntervalSince(lastReport)
            if elapsed >= 1 {
                let fps = Int((Double(framesSinceReport) / elapsed).rounded())
                let dims = CMVideoFormatDescriptionGetDimensions(formatDescription)
                onStats?(fps, CGSize(width: Int(dims.width), height: Int(dims.height)))
                framesSinceReport = 0
                lastReport = now
            }
        }
    }
}
