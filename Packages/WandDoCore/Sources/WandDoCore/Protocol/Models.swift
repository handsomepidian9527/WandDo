import CoreGraphics
import Foundation

// 所有座標一律是 Quartz 全域左上角原點的點座標（Points），可為負值。

public typealias DisplayID = UInt32  // CGDirectDisplayID
public typealias WindowID = UInt32   // CGWindowID

public enum PeerRole: String, Sendable, Codable, Equatable {
    case mac
    case pad
}

public enum VideoCodec: String, Sendable, Codable, Equatable {
    case h264
    case hevc
}

/// Pad → Mac 的第一則訊息。
public struct Handshake: Sendable, Codable, Equatable {
    public var protocolVersion: Int
    public var role: PeerRole
    /// Pad 端首次啟動時產生並持久化的識別碼。Mac 以它辨識已信任裝置（TOFU）。
    public var clientId: UUID
    public var deviceName: String
    public var appVersion: String
    /// Pad 端可硬解的編碼，依偏好排序。
    public var supportedCodecs: [VideoCodec]

    public init(
        protocolVersion: Int = WandDoConstants.protocolVersion,
        role: PeerRole,
        clientId: UUID,
        deviceName: String,
        appVersion: String,
        supportedCodecs: [VideoCodec]
    ) {
        self.protocolVersion = protocolVersion
        self.role = role
        self.clientId = clientId
        self.deviceName = deviceName
        self.appVersion = appVersion
        self.supportedCodecs = supportedCodecs
    }
}

public enum HandshakeStatus: String, Sendable, Codable, Equatable {
    /// 已信任，可開始送指令。
    case accepted
    /// 首次連線，等待 Mac 使用者核准。此時不得送出任何指令。
    case pendingApproval
    /// 被拒絕，連線隨後關閉。
    case rejected
}

/// Mac → Pad 的握手回應。首次連線會先收到 `pendingApproval`，核准後再收到 `accepted`。
public struct HandshakeAck: Sendable, Codable, Equatable {
    public var status: HandshakeStatus
    public var protocolVersion: Int
    /// 拒絕時的原因。
    public var reason: String?
    public var theme: WandDoTheme
    /// 目前串流到 iPad 的顯示器。
    public var streamedDisplayID: DisplayID?
    public var codec: VideoCodec?

    public var isAccepted: Bool { status == .accepted }

    public init(
        status: HandshakeStatus,
        protocolVersion: Int = WandDoConstants.protocolVersion,
        reason: String? = nil,
        theme: WandDoTheme,
        streamedDisplayID: DisplayID? = nil,
        codec: VideoCodec? = nil
    ) {
        self.status = status
        self.protocolVersion = protocolVersion
        self.reason = reason
        self.theme = theme
        self.streamedDisplayID = streamedDisplayID
        self.codec = codec
    }
}

/// Mac → Pad：裝置核准後，邀請 Pad 連入 Video Channel。
/// Pad 以 Control 連線所用的同一個主機位址連到 `port`，並在第一個封包送出 `sessionToken`。
public struct VideoOffer: Sendable, Codable, Equatable {
    public var port: UInt16
    /// 單次使用的 16-byte 憑證（JSON 中為 base64）。
    public var sessionToken: SessionToken
    public var displayId: DisplayID
    /// 編碼後的像素尺寸。
    public var width: Int
    public var height: Int
    public var fps: Int
    public var codec: VideoCodec

    public init(port: UInt16, sessionToken: SessionToken, displayId: DisplayID, width: Int, height: Int, fps: Int, codec: VideoCodec = .h264) {
        self.port = port
        self.sessionToken = sessionToken
        self.displayId = displayId
        self.width = width
        self.height = height
        self.fps = fps
        self.codec = codec
    }
}

public struct DisplayInfo: Sendable, Codable, Equatable, Identifiable {
    public var id: DisplayID
    public var name: String
    /// 全域 Quartz 邊界（`CGDisplayBounds`）。
    public var bounds: CGRect
    /// 扣除 Dock 與選單列後的可用區域，已轉成 Quartz 座標。
    public var visibleBounds: CGRect
    public var backingScale: Double
    public var isPrimary: Bool

    public init(
        id: DisplayID,
        name: String,
        bounds: CGRect,
        visibleBounds: CGRect,
        backingScale: Double,
        isPrimary: Bool
    ) {
        self.id = id
        self.name = name
        self.bounds = bounds
        self.visibleBounds = visibleBounds
        self.backingScale = backingScale
        self.isPrimary = isPrimary
    }
}

public struct DisplaySnapshot: Sendable, Codable, Equatable {
    public var sequence: UInt64
    public var displays: [DisplayInfo]
    public var streamedDisplayID: DisplayID?

    public init(sequence: UInt64, displays: [DisplayInfo], streamedDisplayID: DisplayID?) {
        self.sequence = sequence
        self.displays = displays
        self.streamedDisplayID = streamedDisplayID
    }
}

public struct WindowInfo: Sendable, Codable, Equatable, Identifiable {
    public var id: WindowID
    public var pid: Int32
    public var ownerName: String
    public var title: String?
    public var frame: CGRect
    /// 視窗中心所在的顯示器。
    public var displayID: DisplayID?

    public init(
        id: WindowID,
        pid: Int32,
        ownerName: String,
        title: String? = nil,
        frame: CGRect,
        displayID: DisplayID? = nil
    ) {
        self.id = id
        self.pid = pid
        self.ownerName = ownerName
        self.title = title
        self.frame = frame
        self.displayID = displayID
    }
}

public struct WindowSnapshot: Sendable, Codable, Equatable {
    public var sequence: UInt64
    /// 由最前到最後（全域 z-order）。
    public var windows: [WindowInfo]

    public init(sequence: UInt64, windows: [WindowInfo]) {
        self.sequence = sequence
        self.windows = windows
    }
}

public enum HoverPhase: String, Sendable, Codable, Equatable {
    case began
    case moved
    case ended
}

public struct HoverEvent: Sendable, Codable, Equatable {
    public var phase: HoverPhase
    public var position: CGPoint
    public var displayID: DisplayID
    /// 0（貼近螢幕）...1（感應範圍上緣）。無資料時為 nil。
    public var hoverDistance: Double?
    public var timestamp: TimeInterval

    public init(
        phase: HoverPhase,
        position: CGPoint,
        displayID: DisplayID,
        hoverDistance: Double? = nil,
        timestamp: TimeInterval
    ) {
        self.phase = phase
        self.position = position
        self.displayID = displayID
        self.hoverDistance = hoverDistance
        self.timestamp = timestamp
    }
}

public enum GrabPhase: String, Sendable, Codable, Equatable {
    case began
    case ended
    case cancelled
}

public struct GrabEvent: Sendable, Codable, Equatable {
    public var phase: GrabPhase
    public var position: CGPoint
    public var displayID: DisplayID
    /// Pad 已知目標時填入。nil 時由 Mac 依 `position` 判定。
    public var windowID: WindowID?
    public var timestamp: TimeInterval

    public init(
        phase: GrabPhase,
        position: CGPoint,
        displayID: DisplayID,
        windowID: WindowID? = nil,
        timestamp: TimeInterval
    ) {
        self.phase = phase
        self.position = position
        self.displayID = displayID
        self.windowID = windowID
        self.timestamp = timestamp
    }
}

public enum WindowAction: Sendable, Codable, Equatable {
    case snapLeft
    case snapRight
    case maximize
    case minimize
    /// 拋到另一個顯示器。
    case cast(toDisplay: DisplayID)
}

public struct ActionCommand: Sendable, Codable, Equatable {
    public var action: WindowAction
    public var windowID: WindowID?
    public var timestamp: TimeInterval

    public init(action: WindowAction, windowID: WindowID? = nil, timestamp: TimeInterval) {
        self.action = action
        self.windowID = windowID
        self.timestamp = timestamp
    }
}
