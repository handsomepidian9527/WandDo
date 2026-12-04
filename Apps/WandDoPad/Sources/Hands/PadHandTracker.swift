import AVFoundation
import Foundation
import Observation
import UIKit
import Vision
import WandDoCore

/// iPad 前鏡頭協作追蹤：在 iPad 本機用 Vision 偵測手，只把輕量的關鍵點摘要傳給 Mac。
///
/// - **不傳影像**：送出的 `remoteHandObservation` 只有左右手、位置、姿勢與信心度，每幀約數百 bytes。
/// - 預設關閉，由使用者在 HUD 打開。只有「已連線到 Mac、App 在前景」時才會啟動鏡頭，其餘時間鏡頭一律關閉。
/// - 座標與 Mac 鏡頭使用同一個「使用者視角空間」，Mac 端把兩個鏡頭的資料融合，挑信心度較高的一端驅動光球。
@MainActor
@Observable
final class PadHandTracker {
    enum Status: Equatable {
        case off
        case starting
        case searching
        case tracking
        case denied
        case noCamera
        case failed(String)

        var isRunning: Bool {
            switch self {
            case .starting, .searching, .tracking: true
            default: false
            }
        }

        var text: String {
            switch self {
            case .off: "已關閉"
            case .starting: "啟動中…"
            case .searching: "沒有偵測到手"
            case .tracking: "追蹤中"
            case .denied: "尚未允許相機權限"
            case .noCamera: "找不到前鏡頭"
            case .failed(let message): "無法啟動：\(message)"
            }
        }
    }

    private(set) var status: Status = .off

    /// 送出一幀手部摘要（由 `PadSession` 轉成 Control 訊息）。
    @ObservationIgnored var send: ((HandFrame) -> Void)?

    @ObservationIgnored private let pipeline = PadCameraPipeline()
    @ObservationIgnored private var lastSentHadHands = false

    init() {
        pipeline.onResult = { [weak self] result in
            Task { @MainActor in self?.handle(result) }
        }
    }

    static var authorization: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .video)
    }

    func start() {
        guard !status.isRunning else { return }
        switch Self.authorization {
        case .authorized:
            run()
        case .notDetermined:
            status = .starting
            Task {
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                if granted { run() } else { status = .denied }
            }
        default:
            status = .denied
        }
    }

    /// 停止並關閉前鏡頭。
    func stop() {
        guard status != .off else { return }
        pipeline.stop()
        status = .off
        if lastSentHadHands { send?(.empty) }   // 讓 Mac 立刻知道這一端沒有手了
        lastSentHadHands = false
    }

    private func run() {
        status = .starting
        pipeline.start()
    }

    private func handle(_ result: PadCameraPipeline.Result) {
        guard status != .off, status != .denied else { return }
        switch result {
        case .started:
            status = .searching
        case .noCamera:
            status = .noCamera
        case .failed(let message):
            status = .failed(message)
        case .frame(let frame):
            let next: Status = frame.hands.isEmpty ? .searching : .tracking
            if status != next { status = next }
            // 沒有手的時候不必每幀都送；只在「有手 → 沒有手」時送一次空的。
            if !frame.hands.isEmpty || lastSentHadHands {
                send?(frame)
            }
            lastSentHadHands = !frame.hands.isEmpty
        }
    }
}

final class PadCameraPipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Result: Sendable {
        case started
        case noCamera
        case failed(String)
        case frame(HandFrame)
    }

    var onResult: (@Sendable (Result) -> Void)?

    private let queue = DispatchQueue(label: "wanddo.pad.camera", qos: .userInteractive)
    private let lock = NSLock()
    private let session = AVCaptureSession()
    private let request: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 2
        return r
    }()
    private var running = false

    // 只在 queue 上存取
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var previousPostures: [String: HandPosture] = [:]
    private var frameCounter = 0

    func start() {
        queue.async { [self] in
            guard !lock.withLock({ running }) else { return }
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
                onResult?(.noCamera)
                return
            }
            do {
                let input = try AVCaptureDeviceInput(device: device)
                session.beginConfiguration()
                if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
                guard session.canAddInput(input) else {
                    session.commitConfiguration()
                    onResult?(.failed("無法使用前鏡頭"))
                    return
                }
                session.addInput(input)

                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(self, queue: queue)
                guard session.canAddOutput(output) else {
                    session.commitConfiguration()
                    onResult?(.failed("無法讀取前鏡頭畫面"))
                    return
                }
                session.addOutput(output)

                // 不要鏡射：Core 的 `HandAnalyzer` 會統一轉成使用者視角（和 Mac 鏡頭一致）。
                if let connection = output.connection(with: .video) {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = false
                }
                session.commitConfiguration()

                // 讓畫面方向跟著 iPad 的實際擺放（橫放、直放）轉正，Vision 才能用 .up 判讀。
                rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
                applyRotation()

                lock.withLock { running = true }
                previousPostures.removeAll()
                session.startRunning()
                onResult?(.started)
            } catch {
                onResult?(.failed(error.localizedDescription))
            }
        }
    }

    func stop() {
        queue.async { [self] in
            lock.withLock { running = false }
            if session.isRunning { session.stopRunning() }
            session.beginConfiguration()
            session.inputs.forEach { session.removeInput($0) }
            session.outputs.forEach { session.removeOutput($0) }
            session.commitConfiguration()
            rotationCoordinator = nil
        }
    }

    private func applyRotation() {
        guard let coordinator = rotationCoordinator,
              let connection = session.outputs.first?.connection(with: .video) else { return }
        let angle = coordinator.videoRotationAngleForHorizonLevelCapture
        if connection.isVideoRotationAngleSupported(angle), connection.videoRotationAngle != angle {
            connection.videoRotationAngle = angle
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard lock.withLock({ running }), let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        frameCounter += 1
        if frameCounter % 30 == 0 { applyRotation() }   // 約每秒檢查一次 iPad 是否轉向

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        do { try handler.perform([request]) } catch { return }

        var configuration = HandGestureClassifier.Configuration()
        configuration.aspectRatio = Double(CVPixelBufferGetWidth(pixelBuffer)) / Double(max(CVPixelBufferGetHeight(pixelBuffer), 1))
        let analyzer = HandAnalyzer(classifier: HandGestureClassifier(configuration: configuration))

        var hands: [HandObservation] = []
        var postures: [String: HandPosture] = [:]
        for observation in request.results ?? [] {
            guard let pose = VisionHandAdapter.pose(from: observation) else { continue }
            let key = pose.chirality?.rawValue ?? "unknown"
            guard let hand = analyzer.analyze(pose, previous: previousPostures[key] ?? .unknown) else { continue }
            hands.append(hand)
            postures[key] = hand.posture
        }
        previousPostures = postures
        onResult?(.frame(HandFrame(hands: hands)))
    }
}
