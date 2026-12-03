import CoreMedia
import CoreVideo
import Foundation
import os
import WandDoCore

/// 擷取 → H.264 編碼 → Video 傳輸。所有幀處理都在同一個序列佇列上，不需要額外加鎖。
final class StreamPipeline: @unchecked Sendable {
    private let queue = DispatchQueue(label: "wanddo.stream.pipeline", qos: .userInteractive)
    private let transport: VideoTransportServer
    private let log = Logger(subsystem: "dev.wanddo.mac", category: "stream")
    private let onFailure: @Sendable (String) -> Void

    private var capture: ScreenCaptureSource?
    private var encoder: H264Encoder?
    private var expectedSize = (width: 0, height: 0)

    // 以下只在 `queue` 上存取
    private var lastBuffer: CVPixelBuffer?
    private var basePTS: CMTime = .invalid
    private var lastPTS: CMTime = .invalid
    private var lastForcedKeyframe = Date.distantPast

    init(transport: VideoTransportServer, onFailure: @escaping @Sendable (String) -> Void) {
        self.transport = transport
        self.onFailure = onFailure
    }

    func start(displayID: DisplayID, width: Int, height: Int, fps: Int) async throws {
        expectedSize = (width, height)
        let transport = self.transport

        let encoder = try H264Encoder(configuration: .init(width: width, height: height, fps: fps)) { frame, parameterSets in
            transport.broadcast(frame, parameterSets: parameterSets)
        }
        self.encoder = encoder

        let capture = ScreenCaptureSource(
            queue: queue,
            onFrame: { [weak self] buffer, pts in self?.handle(buffer, pts) },
            onUnexpectedStop: { [weak self] error in self?.onFailure("擷取中斷：\(error.localizedDescription)") }
        )
        self.capture = capture
        do {
            try await capture.start(displayID: displayID, width: width, height: height, fps: fps)
        } catch {
            encoder.invalidate()
            self.encoder = nil
            self.capture = nil
            throw error
        }
    }

    func stop() async {
        let capture = self.capture
        self.capture = nil
        await capture?.stop()
        queue.sync {
            encoder?.invalidate()
            encoder = nil
            lastBuffer = nil
            basePTS = .invalid
            lastPTS = .invalid
        }
    }

    /// 下一幀強制 IDR。畫面靜止時 SCStream 不會送新幀，所以立刻用最後一幀重新編碼，
    /// 讓新連入或塞車恢復的 iPad 馬上拿到畫面。
    func requestKeyframe() {
        queue.async { [self] in
            guard let encoder else { return }
            let now = Date()
            guard now.timeIntervalSince(lastForcedKeyframe) > 0.05 else { return }   // 合併短時間內的重複請求
            lastForcedKeyframe = now
            encoder.requestKeyframe()
            if let buffer = lastBuffer {
                let hostNow = CMClockGetTime(CMClockGetHostTimeClock())
                submit(buffer, pts: hostNow)
            }
        }
    }

    // MARK: 幀處理（在 queue 上）

    private func handle(_ buffer: CVPixelBuffer, _ pts: CMTime) {
        guard encoder != nil else { return }
        if CVPixelBufferGetWidth(buffer) != expectedSize.width || CVPixelBufferGetHeight(buffer) != expectedSize.height {
            log.error("capture size changed: \(CVPixelBufferGetWidth(buffer))x\(CVPixelBufferGetHeight(buffer))")
            onFailure("顯示器解析度改變，請重新連線")
            return
        }
        lastBuffer = buffer
        submit(buffer, pts: pts)
    }

    private func submit(_ buffer: CVPixelBuffer, pts: CMTime) {
        guard let encoder else { return }
        if !basePTS.isValid { basePTS = pts }
        var relative = CMTimeSubtract(pts, basePTS)
        // 時間戳必須嚴格遞增；重新編碼最後一幀時可能比後續擷取幀還新。
        if lastPTS.isValid, relative <= lastPTS { relative = CMTimeAdd(lastPTS, CMTime(value: 1, timescale: 1000)) }
        lastPTS = relative
        do {
            try encoder.encode(buffer, presentationTime: relative)
        } catch {
            log.error("encode failed: \(String(describing: error), privacy: .public)")
        }
    }
}
