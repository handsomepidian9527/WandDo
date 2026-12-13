import Foundation

// 本機人臉防誤用（純邏輯）。
//
// 重要的限制，請在介面與文件裡照實說明：
//   - 這是「降低旁人誤用與誤觸」的輔助，不是安全鎖。
//   - 「認主人臉」用的是 Vision 的 `VNFeaturePrintObservation`：它是一般影像的相似度特徵，不是人臉身分辨識。
//     它擋不住照片，也可能把長得像的人當成你。Apple 沒有在 macOS 提供公開的人臉身分辨識 API。
//   - 全部在本機、離線運算。不保存任何照片；啟用認主時，只有特徵向量存在 Keychain。

/// 某一次檢查看到的一張臉。
public struct FaceReading: Sendable, Equatable {
    /// 頭部左右轉角（度）。0 = 正對鏡頭。Vision 沒有提供時為 nil（不當成轉太側）。
    public var yawDegrees: Double?
    /// 與已註冊樣本之間最小的特徵距離（越小越像）。只有啟用認主、且需要比對時才會計算。
    public var ownerDistance: Float?

    public init(yawDegrees: Double? = nil, ownerDistance: Float? = nil) {
        self.yawDegrees = yawDegrees
        self.ownerDistance = ownerDistance
    }
}

public enum FaceGuardReason: Sendable, Equatable {
    case noFace
    case multipleFaces
    case lookingAway
    case notOwner
    /// 啟用了認主，但 Mac 鏡頭沒有在使用（例如只用 iPad 鏡頭），無法確認是本人。
    case ownerUnverifiable

    /// 顯示在主控台的簡短文字。
    public var text: String {
        switch self {
        case .noFace: "沒有看到臉，已暫停手勢"
        case .multipleFaces: "偵測到多人，已暫停手勢"
        case .lookingAway: "頭轉向太側，已暫停手勢"
        case .notOwner: "不是已註冊的本人，已忽略手勢"
        case .ownerUnverifiable: "Mac 鏡頭沒有開，無法確認是本人，已暫停手勢"
        }
    }
}

public enum FaceGuardState: Sendable, Equatable {
    case active
    case paused(FaceGuardReason)

    public var isPaused: Bool { if case .paused = self { true } else { false } }
}

public struct FaceGuardConfiguration: Sendable, Equatable {
    /// 基礎防護：沒有臉、多人、轉太側就暫停。預設開啟。
    public var basicEnabled = true
    /// 大螢幕友善的寬鬆視角：頭轉角超過這個才算「轉開」。
    public var maxYawDegrees = 45.0
    /// 進階：只接受已註冊的本人。預設關閉，要使用者主動啟用並註冊。
    public var ownerEnabled = false
    /// 特徵距離門檻：小於等於這個值視為本人。越大越寬鬆（越容易把別人當成你）。
    public var ownerThreshold: Float = 0.55
    /// 多久檢查一次（秒）。省電。
    public var checkInterval: TimeInterval = 0.75
    /// 連續幾次檢查都不合格才暫停（避免眨眼、偏頭一下就暫停）。
    public var pauseAfterBadChecks = 2
    /// 暫停之後，一次合格就恢復。
    public var resumeAfterGoodChecks = 1
    public init() {}
}

/// 臉部防護狀態機。時間由呼叫端傳入。
public struct FaceGuard: Sendable {
    public var configuration: FaceGuardConfiguration
    /// 已註冊的樣本數。0 時認主不會生效（避免把自己鎖在外面）。
    public var enrolledSampleCount = 0
    public private(set) var state: FaceGuardState = .active
    /// 最近一次檢查的原因（合格時為 nil）。
    public private(set) var lastVerdict: FaceGuardReason?
    /// 最近一次檢查看到幾張臉、最近的本人距離（給主控台診斷）。
    public private(set) var lastFaceCount = 0
    public private(set) var lastOwnerDistance: Float?

    private var lastCheck: TimeInterval = -.infinity
    private var badStreak = 0
    private var goodStreak = 0

    public init(configuration: FaceGuardConfiguration = FaceGuardConfiguration()) {
        self.configuration = configuration
    }

    /// 認主是否生效：使用者啟用，而且至少有一筆樣本。
    public var ownerActive: Bool { configuration.ownerEnabled && enrolledSampleCount > 0 }
    /// 完全沒有防護被啟用。
    public var isIdle: Bool { !configuration.basicEnabled && !ownerActive }

    /// 現在該不該做一次臉部檢查。
    public func wantsCheck(now: TimeInterval) -> Bool {
        !isIdle && now - lastCheck >= configuration.checkInterval
    }

    /// 是否需要為臉計算本人距離（只在恰好一張臉、且認主生效時）。
    public func needsOwnerDistance(faceCount: Int) -> Bool {
        ownerActive && faceCount >= 1
    }

    public mutating func reset() {
        state = .active
        lastVerdict = nil
        badStreak = 0
        goodStreak = 0
        lastCheck = -.infinity
    }

    /// Mac 鏡頭沒有在使用：沒有臉部資料可以檢查。
    /// 只有基礎防護時不攔（可能只用 iPad 鏡頭）；啟用認主時，無法確認是本人，一律暫停。
    public mutating func noteNoFaceData(now: TimeInterval) {
        lastCheck = now
        lastFaceCount = 0
        lastOwnerDistance = nil
        if ownerActive {
            lastVerdict = .ownerUnverifiable
            state = .paused(.ownerUnverifiable)
        } else {
            lastVerdict = nil
            state = .active
            badStreak = 0
        }
    }

    @discardableResult
    public mutating func ingest(faces: [FaceReading], now: TimeInterval, padFace: FaceSummary? = nil) -> FaceGuardState {
        lastCheck = now
        lastFaceCount = faces.count
        lastOwnerDistance = faces.compactMap(\.ownerDistance).min()
        if isIdle {
            state = .active
            lastVerdict = nil
            return state
        }
        let verdict = evaluate(faces, padFace: padFace)
        lastVerdict = verdict
        if let verdict {
            goodStreak = 0
            badStreak += 1
            if badStreak >= configuration.pauseAfterBadChecks || state.isPaused { state = .paused(verdict) }
        } else {
            badStreak = 0
            goodStreak += 1
            if goodStreak >= configuration.resumeAfterGoodChecks { state = .active }
        }
        return state
    }

    private func evaluate(_ faces: [FaceReading], padFace: FaceSummary?) -> FaceGuardReason? {
        if configuration.basicEnabled {
            if faces.count >= 2 || (padFace?.count ?? 0) >= 2 { return .multipleFaces }
            // 正對已連線的 iPad 也算看著工作區。本人比對仍只採信 Mac 的本機特徵。
            if padFace?.frontal != true {
                if faces.isEmpty { return .noFace }
                if let yaw = faces.first?.yawDegrees, abs(yaw) > configuration.maxYawDegrees { return .lookingAway }
            }
        }
        if ownerActive {
            if faces.isEmpty { return .noFace }
            let matcher = FaceOwnerMatcher(threshold: configuration.ownerThreshold)
            if !faces.contains(where: { matcher.isOwner(distance: $0.ownerDistance) }) { return .notOwner }
        }
        return nil
    }
}

/// 「本人」比對：與每個已註冊樣本算距離，取最小的，小於等於門檻就算本人。
public struct FaceOwnerMatcher: Sendable, Equatable {
    public var threshold: Float

    public init(threshold: Float) {
        self.threshold = threshold
    }

    /// 取多個樣本距離中最小的一個。沒有樣本時回傳 nil（不會被當成本人）。
    public static func bestDistance(_ distances: [Float]) -> Float? {
        distances.filter { $0.isFinite && $0 >= 0 }.min()
    }

    public func isOwner(distance: Float?) -> Bool {
        guard let distance, distance.isFinite else { return false }
        return distance <= threshold
    }

    public func isOwner(distances: [Float]) -> Bool {
        isOwner(distance: Self.bestDistance(distances))
    }
}
