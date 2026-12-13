import AVFoundation
import CoreGraphics
import Foundation
import Observation
import Vision
import WandDoCore

/// 鏡頭魔杖追蹤：用 Mac 前置鏡頭與 Vision 手部姿態，在**本機即時**找出手並分類姿勢。
///
/// - 影像只在記憶體中逐幀處理，不錄影、不存檔、不上傳，也沒有任何網路呼叫。
/// - 輸出的是已分類的手（左右手、姿勢、位置、信心度），不是影像。
/// - 一次最多偵測兩隻手；要用哪一隻（慣用手過濾、雙手模式）由 `HandSelector` 決定，
///   這樣兩隻手同時出現時才不會互相搶光球。
/// - 關閉時立刻 `stopRunning()` 並移除輸入輸出，鏡頭綠燈隨之熄滅。
@MainActor
@Observable
final class CameraWandTracker {
    enum Status: Equatable {
        case off
        case starting
        /// 鏡頭已開啟，但畫面中沒有手。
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
    }

    private(set) var status: Status = .off

    /// 每一幀偵測到的手（可能是空的）。
    @ObservationIgnored var onFrame: ((HandFrame, [CGRect]) -> Void)?
    /// 人臉防護與臉框的檢查結果（約每 0.3 秒一次），沒有影像。
    @ObservationIgnored var onFaces: ((FaceCheckResult) -> Void)?
    @ObservationIgnored private let pipeline = CameraPipeline()

    init() {
        pipeline.onResult = { [weak self] result in
            Task { @MainActor in self?.handle(result) }
        }
    }

    // MARK: 授權

    static var authorization: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .video)
    }

    /// 開始追蹤。尚未決定授權時，會先跳出系統的相機授權詢問。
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

    func setFaceSettings(_ settings: FaceCheckSettings) { pipeline.setFaceSettings(settings) }
    /// 註冊精靈：下一次檢查時，若畫面中恰好一張臉，就擷取一筆特徵向量。
    func requestEnrollmentCapture() { pipeline.requestEnrollmentCapture() }

    /// 停止追蹤並關閉鏡頭（綠燈熄滅）。
    func stop() {
        pipeline.stop()
        status = .off
        onFrame?(.empty, [])
    }

    /// 使用者在系統設定撤銷了相機權限：停止鏡頭，並如實顯示為「尚未允許」。
    func revokeDueToPermission() {
        guard status.isRunning else { return }
        pipeline.stop()
        status = .denied
        onFrame?(.empty, [])
    }

    private func run() {
        status = .starting
        pipeline.start()
    }

    // MARK: 結果

    private func handle(_ result: CameraPipeline.Result) {
        guard status != .off, status != .denied else { return }   // 已關閉後才到達的結果
        switch result {
        case .started:
            status = .searching
        case .noCamera:
            status = .noCamera
        case .failed(let message):
            status = .failed(message)
        case .frame(let frame, let faceBoxes):
            let next: Status = frame.hands.isEmpty ? .searching : .tracking
            if status != next { status = next }
            onFrame?(frame, faceBoxes)
        case .faces(let result):
            onFaces?(result)
        }
    }
}

/// 攝影機擷取與手部姿態偵測。所有工作都在專用佇列上，結果以 `onResult` 回報。
final class CameraPipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Result: Sendable {
        case started
        case noCamera
        case failed(String)
        case frame(HandFrame, [CGRect])
        case faces(FaceCheckResult)
    }

    var onResult: (@Sendable (Result) -> Void)?

    private let queue = DispatchQueue(label: "wanddo.camera", qos: .userInteractive)
    private let lock = NSLock()
    private let session = AVCaptureSession()
    private let request: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 2   // 兩隻手都要看到，才能嚴格過濾而不是讓 Vision 自己挑
        return r
    }()

    // 由 lock 保護
    private var running = false
    private var faceSettings = FaceCheckSettings()
    private var enrollmentRequested = false
    // 只在 queue 上存取
    private let faceChecker = FaceChecker()
    private var lastFaceCheck: TimeInterval = -.infinity
    private var faceBoxes: [CGRect] = []
    private var lastFaceBoxesTime: TimeInterval = -.infinity
    private var faceSummary: FaceSummary?

    // 只在 queue 上存取：每隻手上一幀的姿勢，用來對捏合做遲滯。
    private var previousPostures: [String: HandPosture] = [:]

    func start() {
        queue.async { [self] in
            guard !lock.withLock({ running }) else { return }
            guard let device = Self.findCamera() else {
                onResult?(.noCamera)
                return
            }
            do {
                let input = try AVCaptureDeviceInput(device: device)
                session.beginConfiguration()
                if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }   // 手部偵測不需要高解析度
                guard session.canAddInput(input) else {
                    session.commitConfiguration()
                    onResult?(.failed("無法使用這個鏡頭"))
                    return
                }
                session.addInput(input)

                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true   // 寧可掉幀也不累積延遲
                output.setSampleBufferDelegate(self, queue: queue)
                guard session.canAddOutput(output) else {
                    session.commitConfiguration()
                    onResult?(.failed("無法讀取鏡頭畫面"))
                    return
                }
                session.addOutput(output)
                session.commitConfiguration()

                lock.withLock { running = true }
                previousPostures.removeAll()
                faceBoxes = []
                lastFaceBoxesTime = -.infinity
                faceSummary = nil
                lastFaceCheck = -.infinity
                session.startRunning()
                onResult?(.started)
            } catch {
                onResult?(.failed(error.localizedDescription))
            }
        }
    }

    func setFaceSettings(_ settings: FaceCheckSettings) {
        lock.withLock { faceSettings = settings }
    }

    func requestEnrollmentCapture() {
        lock.withLock { enrollmentRequested = true }
    }

    func stop() {
        queue.async { [self] in
            lock.withLock { running = false; enrollmentRequested = false }
            if session.isRunning { session.stopRunning() }
            // 移除輸入輸出，確保系統釋放鏡頭（綠燈熄滅）。
            session.beginConfiguration()
            session.inputs.forEach { session.removeInput($0) }
            session.outputs.forEach { session.removeOutput($0) }
            session.commitConfiguration()
        }
    }

    private static func findCamera() -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
            ?? AVCaptureDevice.default(for: .video)
    }

    // MARK: AVCaptureVideoDataOutputSampleBufferDelegate

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard lock.withLock({ running }), let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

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
        // 臉框與人臉防護：本機離線，約每 0.3 秒更新；不保存影格。
        let now = ProcessInfo.processInfo.systemUptime
        let (settings, capture) = lock.withLock { (faceSettings, enrollmentRequested) }
        if now - lastFaceCheck >= (capture ? 0.3 : settings.interval) {
            lastFaceCheck = now
            if let result = faceChecker.check(pixelBuffer: pixelBuffer, settings: settings, captureEnrollment: capture) {
                if !result.faceBoxes.isEmpty {
                    faceBoxes = result.faceBoxes
                    lastFaceBoxesTime = now
                } else if now - lastFaceBoxesTime > 1.5 {
                    faceBoxes = []
                }
                faceSummary = result.summary
                if result.enrollmentSample != nil { lock.withLock { enrollmentRequested = false } }
                onResult?(.faces(result))
            } else {
                if now - lastFaceBoxesTime > 1.5 { faceBoxes = [] }
                faceSummary = nil
            }
        }
        onResult?(.frame(HandFrame(hands: hands, face: faceSummary, aspectRatio: configuration.aspectRatio), faceBoxes))
    }
}
