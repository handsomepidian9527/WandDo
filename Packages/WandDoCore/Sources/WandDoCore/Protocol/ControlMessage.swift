import Foundation

/// Control Channel 上的所有訊息。線上格式：`{"type": "...", "payload": {...}}`。
public enum ControlMessage: Sendable, Equatable {
    case hello(Handshake)
    case helloAck(HandshakeAck)
    case displaySnapshot(DisplaySnapshot)
    case windowSnapshot(WindowSnapshot)
    case hover(HoverEvent)
    case grab(GrabEvent)
    case action(ActionCommand)
    case themeChanged(WandDoTheme)
    /// Mac → Pad：核准後邀請連入 Video Channel。
    case videoOffer(VideoOffer)
    /// Pad → Mac：請求立刻輸出一個 IDR 關鍵幀（解碼錯誤、重新對齊時使用）。
    case requestKeyframe
    /// Mac → Pad：視窗鎖定狀態（鎖定、解鎖、鎖定失敗的原因）。
    case lockState(LockState)
    /// Pad → Mac：iPad 前鏡頭協作追蹤的手部關鍵點摘要（左右手、位置、姿勢、信心度）。**不含影像**。
    case remoteHandObservation(RemoteHandObservation)
}

extension ControlMessage: Codable {
    private enum Kind: String, Codable {
        case hello, helloAck, displaySnapshot, windowSnapshot, hover, grab, action, themeChanged, videoOffer, requestKeyframe, lockState, remoteHandObservation
    }

    private enum CodingKeys: String, CodingKey {
        case type, payload
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawType = try container.decode(String.self, forKey: .type)
        guard let kind = Kind(rawValue: rawType) else {
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: container, debugDescription: "未知的訊息類型：\(rawType)"
            )
        }
        switch kind {
        case .hello: self = .hello(try container.decode(Handshake.self, forKey: .payload))
        case .helloAck: self = .helloAck(try container.decode(HandshakeAck.self, forKey: .payload))
        case .displaySnapshot: self = .displaySnapshot(try container.decode(DisplaySnapshot.self, forKey: .payload))
        case .windowSnapshot: self = .windowSnapshot(try container.decode(WindowSnapshot.self, forKey: .payload))
        case .hover: self = .hover(try container.decode(HoverEvent.self, forKey: .payload))
        case .grab: self = .grab(try container.decode(GrabEvent.self, forKey: .payload))
        case .action: self = .action(try container.decode(ActionCommand.self, forKey: .payload))
        case .themeChanged: self = .themeChanged(try container.decode(WandDoTheme.self, forKey: .payload))
        case .videoOffer: self = .videoOffer(try container.decode(VideoOffer.self, forKey: .payload))
        case .requestKeyframe: self = .requestKeyframe
        case .lockState: self = .lockState(try container.decode(LockState.self, forKey: .payload))
        case .remoteHandObservation: self = .remoteHandObservation(try container.decode(RemoteHandObservation.self, forKey: .payload))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .hello(let v): try container.encode(Kind.hello, forKey: .type); try container.encode(v, forKey: .payload)
        case .helloAck(let v): try container.encode(Kind.helloAck, forKey: .type); try container.encode(v, forKey: .payload)
        case .displaySnapshot(let v): try container.encode(Kind.displaySnapshot, forKey: .type); try container.encode(v, forKey: .payload)
        case .windowSnapshot(let v): try container.encode(Kind.windowSnapshot, forKey: .type); try container.encode(v, forKey: .payload)
        case .hover(let v): try container.encode(Kind.hover, forKey: .type); try container.encode(v, forKey: .payload)
        case .grab(let v): try container.encode(Kind.grab, forKey: .type); try container.encode(v, forKey: .payload)
        case .action(let v): try container.encode(Kind.action, forKey: .type); try container.encode(v, forKey: .payload)
        case .themeChanged(let v): try container.encode(Kind.themeChanged, forKey: .type); try container.encode(v, forKey: .payload)
        case .videoOffer(let v): try container.encode(Kind.videoOffer, forKey: .type); try container.encode(v, forKey: .payload)
        case .requestKeyframe: try container.encode(Kind.requestKeyframe, forKey: .type)
        case .lockState(let v): try container.encode(Kind.lockState, forKey: .type); try container.encode(v, forKey: .payload)
        case .remoteHandObservation(let v): try container.encode(Kind.remoteHandObservation, forKey: .type); try container.encode(v, forKey: .payload)
        }
    }
}

/// `ControlMessage` ⇄ JSON `Data`。
public enum ControlMessageCoder {
    public static func encode(_ message: ControlMessage) throws -> Data {
        try JSONEncoder().encode(message)
    }

    public static func decode(_ data: Data) throws -> ControlMessage {
        try JSONDecoder().decode(ControlMessage.self, from: data)
    }
}
