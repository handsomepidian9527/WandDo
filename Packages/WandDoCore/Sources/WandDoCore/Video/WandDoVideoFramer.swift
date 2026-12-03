import Foundation
import Network

/// Video Channel 的訊框：`[type: 1][length: 4 大端][payload]`。
/// 封包型別放在 `NWProtocolFramer.Message` 的 metadata，上層不需要自己解析標頭。
public final class WandDoVideoFramer: NWProtocolFramerImplementation {
    public static let definition = NWProtocolFramer.Definition(implementation: WandDoVideoFramer.self)
    public static let label = "WandDoVideo"
    static let typeKey = "WandDoVideoPacketType"

    public required init(framer: NWProtocolFramer.Instance) {}

    public func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult { .ready }
    public func wakeup(framer: NWProtocolFramer.Instance) {}
    public func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    public func cleanup(framer: NWProtocolFramer.Instance) {}

    public func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        let headerSize = VideoPacketCodec.headerSize
        while true {
            var parsed: (VideoPacketType, Int)?
            var invalid = false
            let ok = framer.parseInput(minimumIncompleteLength: headerSize, maximumLength: headerSize) { buffer, _ in
                guard let buffer, buffer.count >= headerSize else { return 0 }
                do {
                    parsed = try VideoPacketCodec.parseHeader(UnsafeRawBufferPointer(buffer))
                } catch {
                    invalid = true
                }
                return headerSize
            }
            if invalid {
                framer.markFailed(error: .posix(.EPROTO))
                return 0
            }
            guard ok, let (type, length) = parsed else { return headerSize }

            let message = NWProtocolFramer.Message(definition: Self.definition)
            message[Self.typeKey] = type.rawValue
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
        guard let raw = message[Self.typeKey] as? UInt8, let type = VideoPacketType(rawValue: raw) else {
            framer.markFailed(error: .posix(.EINVAL))
            return
        }
        do {
            framer.writeOutput(data: try VideoPacketCodec.header(type: type, payloadLength: messageLength))
            try framer.writeOutputNoCopy(length: messageLength)
        } catch {
            framer.markFailed(error: .posix(.EMSGSIZE))
        }
    }
}

public extension NWConnection {
    /// 送出一個 Video 封包。
    func sendVideoPacket(_ packet: VideoPacket, completion: (@Sendable (NWError?) -> Void)? = nil) {
        let message = NWProtocolFramer.Message(definition: WandDoVideoFramer.definition)
        message[WandDoVideoFramer.typeKey] = packet.type.rawValue
        let context = NWConnection.ContentContext(identifier: WandDoVideoFramer.label, metadata: [message])
        send(content: packet.payload(), contentContext: context, isComplete: true, completion: .contentProcessed { completion?($0) })
    }

    /// 接收一個 Video 封包。處理完需自行再次呼叫。
    func receiveVideoPacket(completion: @escaping @Sendable (Result<VideoPacket, Error>) -> Void) {
        receiveMessage { data, context, _, error in
            if let error {
                completion(.failure(error))
                return
            }
            guard let data, !data.isEmpty,
                  let message = context?.protocolMetadata(definition: WandDoVideoFramer.definition) as? NWProtocolFramer.Message,
                  let raw = message[WandDoVideoFramer.typeKey] as? UInt8,
                  let type = VideoPacketType(rawValue: raw)
            else {
                completion(.failure(NWError.posix(.ECONNRESET)))
                return
            }
            completion(Result { try VideoPacket(type: type, payload: data) })
        }
    }
}
