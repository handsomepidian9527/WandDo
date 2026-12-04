import AVFoundation
import CoreGraphics
import Foundation
import Observation
import Vision
import WandDoCore

/// 鏡頭魔杖追蹤：用 Mac 前置鏡頭與 Vision 手部姿態，在**本機即時**找出握筆手的位置。
///
/// - 影像只在記憶體中逐幀處理，不錄影、不存檔、不上傳，也沒有任何網路呼叫。
/// - 追蹤點是食指與拇指指尖的中點（握筆處）；只有一指可信時退回該指尖。
///   所以筆尖朝向電腦或筆尾朝向電腦都一樣追得到。
/// - 關閉時立刻 `stopRunning()` 並移除輸入輸出，鏡頭綠燈隨之熄滅。
@MainActor
@Observable
final class CameraWandTracker {
    enum Status: Equatable {
        case off
        case starting
        /// 鏡頭開著，但畫面中沒有偵測到手。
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

    /// 偵測到手時回傳 Quartz 全域座標；手消失一小段時間後回傳 nil。
    @ObservationIgnored var onPoint: ((CGPoint?) -> Void)?
    /// 追蹤範圍（Quartz 全域座標）。通常是所有螢幕的聯集或單一螢幕。
    @ObservationIgnored var boundsProvider: () -> CGRect = { .zero }

    /// 手的移動範圍（佔鏡頭畫面的比例）。越小，手移動越少就能掃過整個螢幕。
    @ObservationIgnored var reach = 0.7 { didSet { applyConfiguration() } }
    /// 平滑度 0...1。越大越穩、越慢。
    @ObservationIgnored var smoothing = 0.5 { didSet { applyConfiguration() } }

    @ObservationIgnored private let pipeline = CameraPipeline()

    init() {
        pipeline.onResult = { [weak self] result in
            Task { @MainActor in self?.handle(result) }
        }
        applyConfiguration()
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

    /// 停止追蹤並關閉鏡頭（綠燈熄滅）。
    func stop() {
        pipeline.stop()
        status = .off
        onPoint?(nil)
    }

    /// 使用者在系統設定撤銷了相機權限：停止鏡頭，並如實顯示為「尚未允許」。
    func revokeDueToPermission() {
        guard status.isRunning else { return }
        pipeline.stop()
        status = .denied
        onPoint?(nil)
    }

    private func run() {
        status = .starting
        pipeline.start()
    }

    // MARK: 結果

    private func handle(_ result: CameraPipeline.Result) {
        guard status != .off else { return }   // 已關閉後才到達的結果
        switch result {
        case .started:
            status = .searching
        case .noCamera:
            status = .noCamera
        case .failed(let message):
            status = .failed(message)
        case .lost:
            status = .searching
            onPoint?(nil)
        case .point(let normalized):
            let bounds = boundsProvider()
            guard bounds.width > 0, bounds.height > 0 else { return }
            status = .tracking
            onPoint?(CameraPointMapper.quartzPoint(normalized: normalized, in: bounds))
        }
    }

    private func applyConfiguration() {
        // 以畫面中心為準縮放有效區域；預設 0.7×0.6（reach = 0.7）。
        let width = min(max(reach, 0.3), 1)
        let height = width * (CameraPointMapper.defaultActiveRegion.height / CameraPointMapper.defaultActiveRegion.width)
        let region = CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
        // 平滑度 0 → 截止頻率 3 Hz（跟手），1 → 0.5 Hz（很穩）。
        let cutoff = 3.0 - 2.5 * min(max(smoothing, 0), 1)
        pipeline.configure(region: region, minCutoff: cutoff)
    }
}

/// 攝影機擷取與手部姿態偵測。所有工作都在專用佇列上，結果以 `onResult` 回報。
final class CameraPipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Result: Sendable {
        case started
        case noCamera
        case failed(String)
        case lost
        /// 已鏡射、濾波、夾緊的螢幕正規化座標（左上原點）。
        case point(CGPoint)
    }

    /// 手離開畫面多久之後才視為「消失」。
    private static let lostTimeout: TimeInterval = 0.3

    var onResult: (@Sendable (Result) -> Void)?

    private let queue = DispatchQueue(label: "wanddo.camera", qos: .userInteractive)
    private let lock = NSLock()
    private let session = AVCaptureSession()
    private let request: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 1
        return r
    }()

    // 以下由 lock 保護
    private var region = CameraPointMapper.defaultActiveRegion
    private var filter = OneEuroFilter2D(minCutoff: 1.75, beta: 12)
    private var running = false

    // 只在 queue 上存取
    private var lastSeen = Date.distantPast
    private var reportedLost = true

    func configure(region: CGRect, minCutoff: Double) {
        lock.withLock {
            self.region = region
            filter.minCutoff = minCutoff
        }
    }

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

                lock.withLock { filter.reset(); running = true }
                lastSeen = .distantPast
                reportedLost = true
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

        let now = Date()
        if let hand = request.results?.first,
           let point = Self.wandPoint(in: hand) {
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            let smoothed: CGPoint = lock.withLock {
                let mapped = CameraPointMapper.screenPoint(visionPoint: point, activeRegion: region)
                return filter.filter(mapped, at: timestamp)
            }
            lastSeen = now
            reportedLost = false
            onResult?(.point(smoothed))
        } else if !reportedLost, now.timeIntervalSince(lastSeen) > Self.lostTimeout {
            reportedLost = true
            lock.withLock { filter.reset() }
            onResult?(.lost)
        }
    }

    private static func wandPoint(in hand: VNHumanHandPoseObservation) -> CGPoint? {
        func joint(_ name: VNHumanHandPoseObservation.JointName) -> WandPointSelector.Joint? {
            guard let p = try? hand.recognizedPoint(name) else { return nil }
            return WandPointSelector.Joint(point: p.location, confidence: p.confidence)
        }
        return WandPointSelector.select(indexTip: joint(.indexTip), thumbTip: joint(.thumbTip))
    }
}
