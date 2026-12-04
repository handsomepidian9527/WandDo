import Foundation

/// Mac 端已信任的 Pad 裝置（Trust-on-First-Use）。
public struct TrustedDevice: Sendable, Codable, Equatable, Identifiable {
    public var clientId: UUID
    public var deviceName: String
    public var trustedAt: Date
    public var id: UUID { clientId }

    public init(clientId: UUID, deviceName: String, trustedAt: Date = Date()) {
        self.clientId = clientId
        self.deviceName = deviceName
        self.trustedAt = trustedAt
    }
}

/// 已信任裝置清單。以 `clientId` 為鍵；裝置改名時更新顯示名稱，不需重新核准。
///
/// 注意：v0.1 沒有 TLS-PSK，`clientId` 在區網上是明文，無法防止刻意竊聽後冒名的攻擊（v0.2.0 處理）。
public struct TrustedDeviceStore: Sendable {
    public static let userDefaultsKey = "wanddo.trustedDevices"

    // UserDefaults 本身是執行緒安全的；這裡用 nonisolated(unsafe) 避開舊 SDK 對 Sendable 的標註差異。
    nonisolated(unsafe) private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func all() -> [TrustedDevice] {
        guard let data = defaults.data(forKey: Self.userDefaultsKey),
              let devices = try? JSONDecoder().decode([TrustedDevice].self, from: data)
        else { return [] }
        return devices.sorted { $0.trustedAt < $1.trustedAt }
    }

    public func isTrusted(clientId: UUID) -> Bool {
        all().contains { $0.clientId == clientId }
    }

    /// 新增或更新（依 `clientId`）。
    public func trust(_ device: TrustedDevice) {
        var devices = all().filter { $0.clientId != device.clientId }
        devices.append(device)
        save(devices)
    }

    /// 更新已信任裝置的顯示名稱；不存在則不做事。
    public func updateName(_ name: String, for clientId: UUID) {
        var devices = all()
        guard let index = devices.firstIndex(where: { $0.clientId == clientId }),
              devices[index].deviceName != name else { return }
        devices[index].deviceName = name
        save(devices)
    }

    public func forget(clientId: UUID) {
        save(all().filter { $0.clientId != clientId })
    }

    public func removeAll() {
        defaults.removeObject(forKey: Self.userDefaultsKey)
    }

    private func save(_ devices: [TrustedDevice]) {
        if let data = try? JSONEncoder().encode(devices) {
            defaults.set(data, forKey: Self.userDefaultsKey)
        }
    }
}

public extension ControlMessage {
    /// Pad 送往 Mac、會操作 Mac 的指令（hover / grab / action，其中 action 含 cast；requestKeyframe；以及會驅動光球與手勢的 remoteHandObservation）。
    /// 這些訊息在裝置核准前一律不得執行。
    var isPadCommand: Bool {
        switch self {
        case .hover, .grab, .action, .requestKeyframe, .remoteHandObservation: return true
        case .hello, .helloAck, .displaySnapshot, .windowSnapshot, .themeChanged, .videoOffer, .lockState: return false
        }
    }
}

/// 單一連線的授權狀態機（Mac 端使用，純邏輯、無 I/O）。
///
/// 規則：
/// 1. 第一則訊息必須是合法的 `hello`。
/// 2. 已信任的 `clientId` 直接放行；未知的 `clientId` 進入 `pendingApproval`，等使用者核准。
/// 3. 核准前收到任何指令（hover / grab / action）一律丟棄並中斷連線，指令不會被執行。
/// 4. 只有 `trusted` 狀態的指令會以 `.deliver` 交給上層。
public struct PeerAuthorizer: Sendable {
    public enum State: Sendable, Equatable {
        case awaitingHello
        case pendingApproval(Handshake)
        case trusted(Handshake)
        case rejected
    }

    public enum DropReason: Sendable, Equatable {
        case commandBeforeHandshake
        case commandBeforeApproval
        case commandAfterRejection
        case duplicateHello
        case unexpectedMessage
        case invalidRole
        case unsupportedVersion
    }

    public enum Output: Sendable, Equatable {
        /// 回覆握手狀態（呼叫端補上主題等欄位後送出）。
        case reply(HandshakeStatus, reason: String?)
        /// 需要使用者核准。
        case needsApproval(Handshake)
        /// 使用者核准了新裝置，呼叫端應寫入信任清單。
        case persistTrust(Handshake)
        /// 連線已進入 trusted，可推送快照。
        case trustEstablished(Handshake)
        /// 已授權的指令。
        case deliver(ControlMessage)
        case dropped(DropReason)
        case disconnect
    }

    public private(set) var state: State = .awaitingHello

    public init() {}

    public var isTrusted: Bool {
        if case .trusted = state { return true }
        return false
    }

    /// - Parameter isTrusted: 查詢 `clientId` 是否已在信任清單。
    public mutating func receive(_ message: ControlMessage, isTrusted lookup: (UUID) -> Bool) -> [Output] {
        switch state {
        case .awaitingHello:
            guard case .hello(let hello) = message else {
                state = .rejected
                return [.dropped(message.isPadCommand ? .commandBeforeHandshake : .unexpectedMessage), .disconnect]
            }
            if hello.role != .pad {
                return reject(.invalidRole, reason: "不支援的裝置角色")
            }
            if hello.protocolVersion != WandDoConstants.protocolVersion {
                return reject(.unsupportedVersion, reason: "協定版本不符（Mac：\(WandDoConstants.protocolVersion)，iPad：\(hello.protocolVersion)）")
            }
            if lookup(hello.clientId) {
                state = .trusted(hello)
                return [.reply(.accepted, reason: nil), .trustEstablished(hello)]
            }
            state = .pendingApproval(hello)
            return [.reply(.pendingApproval, reason: nil), .needsApproval(hello)]

        case .pendingApproval:
            state = .rejected
            return [.dropped(message.isPadCommand ? .commandBeforeApproval : .unexpectedMessage), .disconnect]

        case .trusted:
            switch message {
            case .hover, .grab, .action, .requestKeyframe, .remoteHandObservation:
                return [.deliver(message)]
            case .hello:
                return [.dropped(.duplicateHello)]
            case .helloAck, .displaySnapshot, .windowSnapshot, .themeChanged, .videoOffer, .lockState:
                return [.dropped(.unexpectedMessage)]
            }

        case .rejected:
            return [.dropped(.commandAfterRejection)]
        }
    }

    /// 使用者核准。僅在 `pendingApproval` 有效。
    public mutating func approve() -> [Output] {
        guard case .pendingApproval(let hello) = state else { return [] }
        state = .trusted(hello)
        return [.persistTrust(hello), .reply(.accepted, reason: nil), .trustEstablished(hello)]
    }

    /// 使用者拒絕或逾時。僅在 `pendingApproval` 有效。
    public mutating func reject(reason: String) -> [Output] {
        guard case .pendingApproval = state else { return [] }
        state = .rejected
        return [.reply(.rejected, reason: reason), .disconnect]
    }

    private mutating func reject(_ drop: DropReason, reason: String) -> [Output] {
        state = .rejected
        return [.dropped(drop), .reply(.rejected, reason: reason), .disconnect]
    }
}
