import Foundation
import Network

/// Control Channel 的 4-byte Length-Prefixed 訊框。
///
/// 輸出：`[UInt32 大端長度][payload]`。輸入：累積到完整一則才交給上層，
/// 每次 `receiveMessage` 恰好得到一則 JSON。
public final class WandDoControlFramer: NWProtocolFramerImplementation {
    public static let definition = NWProtocolFramer.Definition(implementation: WandDoControlFramer.self)
    public static let label = "WandDoControl"

    public required init(framer: NWProtocolFramer.Instance) {}

    public func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult { .ready }

    public func wakeup(framer: NWProtocolFramer.Instance) {}

    public func stop(framer: NWProtocolFramer.Instance) -> Bool { true }

    public func cleanup(framer: NWProtocolFramer.Instance) {}

    public func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        let headerSize = LengthPrefixCodec.headerSize
        while true {
            var payloadLength: Int?
            var invalid = false
            let parsed = framer.parseInput(minimumIncompleteLength: headerSize, maximumLength: headerSize) { buffer, _ in
                guard let buffer, buffer.count >= headerSize else { return 0 }
                do {
                    payloadLength = try LengthPrefixCodec.decodeLength(from: UnsafeRawBufferPointer(buffer))
                } catch {
                    invalid = true
                }
                return headerSize
            }
            if invalid {
                framer.markFailed(error: .posix(.EMSGSIZE))
                return 0
            }
            guard parsed, let length = payloadLength else { return headerSize }

            let message = NWProtocolFramer.Message(definition: Self.definition)
            // 回傳 false 表示 payload 尚未收齊，framer 會在更多資料到達時再次呼叫。
            if !framer.deliverInputNoCopy(length: length, message: message, isComplete: true) {
                return 0
            }
        }
    }

    public func handleOutput(
        framer: NWProtocolFramer.Instance,
        message: NWProtocolFramer.Message,
        messageLength: Int,
        isComplete: Bool
    ) {
        do {
            framer.writeOutput(data: try LengthPrefixCodec.header(forPayloadLength: messageLength))
            try framer.writeOutputNoCopy(length: messageLength)
        } catch {
            framer.markFailed(error: .posix(.EMSGSIZE))
        }
    }
}
