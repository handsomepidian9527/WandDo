import Foundation
import os
import WandDoCore

/// 串流生命週期。
///
/// - 只有在裝置通過 `PeerAuthorizer` 後，`ControlServer` 才會呼叫 `makeOffer()`，
///   這時才啟動 `VideoTransportServer`（動態 port）並發出單次憑證。
/// - 第一個 Video 連線通過驗證才開始 `SCStream`（系統的錄製指示燈此時才亮）。
/// - 最後一個 Video 連線斷開，或所有已核准裝置離線，就停止 `SCStream`。
@MainActor
final class VideoStreamCoordinator {
    private static let fps = 60

    private let displayMonitor: DisplayMonitor
    private let log = Logger(subsystem: "dev.wanddo.mac", category: "stream")

    private var transport: VideoTransportServer?
    private var pipeline: StreamPipeline?
    private var port: UInt16?
    private var authenticated: Set<SessionToken> = []
    private var isStartingPipeline = false

    /// 要串流的顯示器（由 `AppModel` 依選單偏好與目前接上的螢幕決定）。
    var selectedDisplayID: DisplayID?

    private(set) var statusText = "未串流"
    private(set) var isStreaming = false
    var onChange: (() -> Void)?
    /// 需要螢幕錄製權限時通知 UI（引導使用者到系統設定）。
    var onScreenCapturePermissionNeeded: (() -> Void)?

    init(displayMonitor: DisplayMonitor) {
        self.displayMonitor = displayMonitor
    }

    // MARK: Offer

    /// 為一個已核准的裝置準備 Video 邀請。無法串流時回傳 nil，並更新 `statusText`。
    func makeOffer() async -> VideoOffer? {
        guard Permissions.isScreenCaptureGranted else {
            setStatus("需要「螢幕錄製」權限才能串流", streaming: false)
            Permissions.requestScreenCapture()
            onScreenCapturePermissionNeeded?()
            return nil
        }
        guard let display = selectedDisplayID.flatMap({ displayMonitor.display(id: $0) }) else {
            setStatus("沒有可串流的顯示器", streaming: false)
            return nil
        }
        do {
            let transport = ensureTransport()
            let port = try await transport.start()
            self.port = port

            let token = SessionToken.random()
            transport.expectSession(token)
            let size = StreamGeometry.outputSize(pointSize: display.bounds.size, backingScale: display.backingScale)
            if !isStreaming { setStatus("等待 iPad 連入影像：\(display.name)", streaming: false) }
            return VideoOffer(port: port, sessionToken: token, displayId: display.id,
                              width: size.width, height: size.height, fps: Self.fps)
        } catch {
            log.error("video listener failed: \(error.localizedDescription, privacy: .public)")
            setStatus("影像服務啟動失敗：\(error.localizedDescription)", streaming: false)
            return nil
        }
    }

    /// 作廢某個裝置的憑證與連線（控制連線斷開時呼叫）。
    func revoke(_ token: SessionToken) {
        transport?.revoke(token)
    }

    /// 已核准的控制連線數量變動。歸零時關閉影像服務並釋放所有資源。
    func trustedPeerCountChanged(_ count: Int) {
        if count == 0 { stopAll() }
    }

    func requestKeyframe() {
        pipeline?.requestKeyframe()
    }

    /// 停止擷取與影像監聽，中斷所有影像連線。串流目標改變時使用。
    func stopAll() {
        authenticated.removeAll()
        transport?.stop()
        transport = nil
        port = nil
        stopPipeline()
        setStatus("未串流", streaming: false)
    }

    // MARK: 傳輸事件

    private func ensureTransport() -> VideoTransportServer {
        if let transport { return transport }
        let server = VideoTransportServer { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        transport = server
        return server
    }

    private func handle(_ event: VideoTransportServer.Event) {
        switch event {
        case .clientAuthenticated(let token):
            authenticated.insert(token)
            startPipelineIfNeeded()

        case .clientDisconnected(let token):
            authenticated.remove(token)
            if authenticated.isEmpty { stopPipeline() }

        case .keyframeNeeded:
            pipeline?.requestKeyframe()

        case .connectionRejected(let reason):
            log.notice("video connection rejected: \(String(describing: reason), privacy: .public)")
        }
    }

    // MARK: 擷取管線

    private func startPipelineIfNeeded() {
        guard pipeline == nil, !isStartingPipeline,
              let display = selectedDisplayID.flatMap({ displayMonitor.display(id: $0) }),
              let transport
        else { return }
        isStartingPipeline = true
        let size = StreamGeometry.outputSize(pointSize: display.bounds.size, backingScale: display.backingScale)

        let pipeline = StreamPipeline(transport: transport) { [weak self] message in
            Task { @MainActor in self?.pipelineFailed(message) }
        }
        Task {
            defer { isStartingPipeline = false }
            do {
                try await pipeline.start(displayID: display.id, width: size.width, height: size.height, fps: Self.fps)
                // 啟動期間若連線都已離開，立刻收掉。
                guard !authenticated.isEmpty else {
                    await pipeline.stop()
                    return
                }
                self.pipeline = pipeline
                log.notice("capture started display=\(display.id) \(size.width)x\(size.height)")
                setStatus("串流中：\(display.name)・\(size.width)×\(size.height)・\(Self.fps) fps・\(authenticated.count) 台", streaming: true)
                pipeline.requestKeyframe()
            } catch {
                log.error("pipeline start failed: \(error.localizedDescription, privacy: .public)")
                stopAll()
                setStatus("無法開始串流：\(error.localizedDescription)", streaming: false)
            }
        }
    }

    private func stopPipeline() {
        guard let pipeline else { return }
        self.pipeline = nil
        Task {
            await pipeline.stop()   // 停止 SCStream，系統錄製指示燈熄滅
            log.notice("capture stopped")
        }
        if isStreaming { setStatus("等待 iPad 連入影像", streaming: false) }
    }

    private func pipelineFailed(_ message: String) {
        log.error("pipeline failure: \(message, privacy: .public)")
        stopAll()
        setStatus(message, streaming: false)
    }

    private func setStatus(_ text: String, streaming: Bool) {
        statusText = text
        isStreaming = streaming
        onChange?()
    }
}
