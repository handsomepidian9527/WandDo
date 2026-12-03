import Foundation

/// 單一 Video 連線的抗塞車閘門（純邏輯）。
///
/// 為了不讓延遲越積越久：
/// - 送出但尚未完成的幀數達到 `maxInFlight` 時，丟棄新幀。
/// - 一旦丟過幀，後面的非關鍵幀都參考到了不存在的畫面，所以持續丟，直到收到新的 IDR。
/// - 等 in-flight 完全排空（網路恢復）後，呼叫端要請編碼器補發一次 IDR。
public struct VideoBackpressureGate: Sendable, Equatable {
    public enum Decision: Sendable, Equatable {
        case send
        case drop
    }

    public let maxInFlight: Int
    public private(set) var inFlight = 0
    /// true 表示在等下一個 IDR；等到之前，所有非關鍵幀都會被丟棄。
    public private(set) var waitingForKeyframe = true
    private var keyframeRequested = false

    public init(maxInFlight: Int = 3) {
        precondition(maxInFlight > 0)
        self.maxInFlight = maxInFlight
    }

    /// 要送一幀之前呼叫。回傳 `.send` 時，呼叫端必須在送完後呼叫 `completed()`。
    public mutating func submit(isKeyframe: Bool) -> Decision {
        if waitingForKeyframe && !isKeyframe { return .drop }
        if inFlight >= maxInFlight {
            waitingForKeyframe = true
            if isKeyframe { keyframeRequested = false }   // 關鍵幀本身被丟了，恢復後需要再要一次
            return .drop
        }
        inFlight += 1
        if isKeyframe {
            waitingForKeyframe = false
            keyframeRequested = false
        }
        return .send
    }

    /// 一幀送出完成（成功或失敗皆呼叫）。
    public mutating func completed() {
        inFlight = max(0, inFlight - 1)
    }

    /// 是否該請編碼器補發 IDR。每次需求只會回傳一次 true。
    /// 條件：正在等 IDR、尚未請求過、且 in-flight 已排空。新連線一開始也是這個狀態。
    public mutating func needsKeyframeRequest() -> Bool {
        guard waitingForKeyframe, !keyframeRequested, inFlight == 0 else { return false }
        keyframeRequested = true
        return true
    }
}
