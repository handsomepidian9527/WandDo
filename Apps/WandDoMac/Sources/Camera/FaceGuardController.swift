import Foundation
import Observation
import WandDoCore

/// 本機人臉防護的控制器：基礎防護（沒人、多人、轉太側）與進階「認主」。
///
/// 隱私與限制（也會顯示在主控台）：
/// - 全部在這台 Mac 離線運算，不保存任何照片，不上傳。
/// - 認主用 Vision 的影像特徵向量，**只存在 Keychain**。它是降低旁人誤用的輔助，不是安全鎖：
///   擋不住照片，也可能把長得像的人當成你。
@MainActor
@Observable
final class FaceGuardController {
    private enum Keys {
        static let basic = "wanddo.faceGuard.basic"
        static let owner = "wanddo.faceGuard.owner"
        static let threshold = "wanddo.faceGuard.ownerThreshold"
    }

    /// 基礎防護（預設開啟）。
    var basicEnabled: Bool {
        didSet { UserDefaults.standard.set(basicEnabled, forKey: Keys.basic); applyConfiguration() }
    }
    /// 進階認主（預設關閉，要註冊過至少一筆樣本才會生效）。
    var ownerEnabled: Bool {
        didSet { UserDefaults.standard.set(ownerEnabled, forKey: Keys.owner); applyConfiguration() }
    }
    /// 本人比對的寬鬆度：特徵距離小於等於這個值視為本人。
    var ownerThreshold: Double {
        didSet { UserDefaults.standard.set(ownerThreshold, forKey: Keys.threshold); applyConfiguration() }
    }

    private(set) var state: FaceGuardState = .active
    private(set) var enrolledCount = 0
    private(set) var lastFaceCount = 0
    private(set) var lastOwnerDistance: Float?
    /// 註冊精靈。
    private(set) var enrollment = FaceEnrollment()
    private(set) var isEnrolling = false
    private(set) var enrollmentMessage: String?
    private(set) var storeError: String?

    @ObservationIgnored var onPauseChange: ((FaceGuardReason?) -> Void)?
    @ObservationIgnored var onSettingsChange: ((FaceCheckSettings) -> Void)?
    @ObservationIgnored var requestCapture: (() -> Void)?
    /// 查詢 Mac 鏡頭是否在用。
    @ObservationIgnored var cameraRunningProvider: (() -> Bool)?
    @ObservationIgnored private var guardLogic = FaceGuard()
    @ObservationIgnored private let store: any FaceTemplateStoring
    @ObservationIgnored private var templates: [Data] = []
    @ObservationIgnored private var cameraRunning = false
    @ObservationIgnored private var lastFaces: [FaceReading] = []
    @ObservationIgnored private var tick: Timer?

    init(store: any FaceTemplateStoring = KeychainFaceTemplateStore()) {
        self.store = store
        let defaults = UserDefaults.standard
        basicEnabled = defaults.object(forKey: Keys.basic) as? Bool ?? true
        ownerEnabled = defaults.bool(forKey: Keys.owner)
        ownerThreshold = defaults.object(forKey: Keys.threshold) as? Double ?? 0.45
        do {
            templates = try store.load()
        } catch {
            storeError = "讀取已註冊的人臉特徵失敗：\(error.localizedDescription)"
        }
        enrolledCount = templates.count
        applyConfiguration()
    }

    func start() {
        guard tick == nil else { return }
        // Mac 鏡頭沒有在用時沒有臉部資料：定時更新狀態（啟用認主時會因為無法確認而暫停）。
        tick = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.idleTick() }
        }
    }

    func stop() {
        tick?.invalidate()
        tick = nil
    }

    /// Mac 鏡頭開關。關閉時沒有臉部資料。
    func noteCamera(running: Bool) {
        cameraRunning = running
        if !running { idleTick() } else { publish() }
    }

    var isOwnerEffective: Bool { guardLogic.ownerActive }
    var statusText: String {
        switch state {
        case .active:
            if guardLogic.isIdle { return "已關閉" }
            return cameraRunning ? "正常（看到 \(lastFaceCount) 張臉）" : "Mac 鏡頭沒有開，沒有臉部資料"
        case .paused(let reason):
            return reason.text
        }
    }

    // MARK: 設定

    private func applyConfiguration() {
        var c = FaceGuardConfiguration()
        c.basicEnabled = basicEnabled
        c.ownerEnabled = ownerEnabled
        c.ownerThreshold = Float(ownerThreshold)
        guardLogic.configuration = c
        guardLogic.enrolledSampleCount = enrolledCount
        pushSettings()
        publish()
    }

    private func pushSettings() {
        var settings = FaceCheckSettings()
        settings.enabled = !guardLogic.isIdle || isEnrolling
        settings.interval = isEnrolling ? 0.3 : guardLogic.configuration.checkInterval
        settings.wantsOwnerDistance = guardLogic.ownerActive
        settings.templates = templates
        onSettingsChange?(settings)
    }

    // MARK: 檢查結果

    func handle(_ result: FaceCheckResult, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lastFaces = result.faces
        if isEnrolling {
            updateEnrollment(result)
            return
        }
        guardLogic.ingest(faces: result.faces, now: now)
        publish()
    }

    /// 把目前的設定送給鏡頭管線。
    func pushSettingsNow() { applyConfiguration() }

    private func idleTick() {
        let now = ProcessInfo.processInfo.systemUptime
        if let running = cameraRunningProvider?() { cameraRunning = running }
        if !cameraRunning, !isEnrolling {
            guardLogic.noteNoFaceData(now: now)
            publish()
        }
    }

    private func publish() {
        let newState = guardLogic.state
        lastFaceCount = guardLogic.lastFaceCount
        lastOwnerDistance = guardLogic.lastOwnerDistance
        enrolledCount = templates.count
        if newState != state { state = newState }
        if case .paused(let reason) = state { onPauseChange?(reason) } else { onPauseChange?(nil) }
    }

    // MARK: 註冊精靈

    func beginEnrollment() {
        enrollment.reset()
        isEnrolling = true
        enrollmentMessage = cameraRunning ? "請看著鏡頭，按「擷取這一角度」。" : "請先在「鏡頭魔杖追蹤」打開前置鏡頭。"
        guardLogic.reset()
        onPauseChange?(nil)           // 註冊期間不暫停手勢，也不擋任何東西
        pushSettings()
    }

    func cancelEnrollment() {
        isEnrolling = false
        enrollment.reset()
        enrollmentMessage = nil
        pushSettings()
    }

    /// 按下「擷取這一角度」。
    func captureCurrentStep() {
        guard isEnrolling, cameraRunning else { enrollmentMessage = "前置鏡頭沒有開"; return }
        switch enrollment.check(faces: lastFaces) {
        case .ready: requestCapture?()
        case let other: enrollmentMessage = other.message
        }
    }

    private func updateEnrollment(_ result: FaceCheckResult) {
        if let sample = result.enrollmentSample, enrollment.check(faces: result.faces) == .ready {
            _ = enrollment.capture(sample)
            if enrollment.isComplete { finishEnrollment() } else { enrollmentMessage = "已記下。下一步：\(enrollment.currentStep?.title ?? "")" }
        } else {
            enrollmentMessage = enrollment.check(faces: result.faces).message ?? "可以擷取了"
        }
    }

    private func finishEnrollment() {
        do {
            try store.save(enrollment.samples)
            templates = enrollment.samples
            enrolledCount = templates.count
            storeError = nil
            enrollmentMessage = "完成：已把 \(templates.count) 筆特徵向量存進 Keychain（沒有保存任何照片）。要使用請打開「只接受我本人」。"
        } catch {
            storeError = "存進 Keychain 失敗：\(error.localizedDescription)"
            enrollmentMessage = nil
        }
        isEnrolling = false
        enrollment.reset()
        applyConfiguration()
    }

    /// 一鍵永久清除已註冊的人臉特徵（立刻從 Keychain 刪除）。
    func clearEnrolledFaces() {
        do {
            try store.deleteAll()
            storeError = nil
        } catch {
            storeError = "清除失敗：\(error.localizedDescription)"
            return
        }
        templates = []
        enrolledCount = 0
        ownerEnabled = false
        enrollmentMessage = "已清除。Keychain 裡沒有任何已註冊的人臉特徵。"
        guardLogic.reset()
        applyConfiguration()
    }
}
