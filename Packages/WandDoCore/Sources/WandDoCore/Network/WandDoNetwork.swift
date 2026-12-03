import Foundation
import Network

public enum WandDoNetwork {

    /// Control Channel：TCP_NODELAY + peer-to-peer（Wi-Fi、AWDL、USB-C 網路）+ Length-Prefixed 訊框。
    public static func controlParameters() -> NWParameters {
        let parameters = baseParameters()
        parameters.defaultProtocolStack.applicationProtocols.insert(
            NWProtocolFramer.Options(definition: WandDoControlFramer.definition), at: 0
        )
        return parameters
    }

    /// Video Channel：同樣的低延遲 TCP 設定，套用 Video 訊框（`[type][length][payload]`）。
    public static func videoParameters() -> NWParameters {
        let parameters = baseParameters()
        parameters.defaultProtocolStack.applicationProtocols.insert(
            NWProtocolFramer.Options(definition: WandDoVideoFramer.definition), at: 0
        )
        return parameters
    }

    private static func baseParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = true
        return parameters
    }

    /// 送出訊息時使用的 context，會把訊息交給 `WandDoControlFramer`。
    public static func controlContext() -> NWConnection.ContentContext {
        NWConnection.ContentContext(
            identifier: WandDoControlFramer.label,
            metadata: [NWProtocolFramer.Message(definition: WandDoControlFramer.definition)]
        )
    }
}

public extension NWConnection {
    /// 編碼並送出一則 Control 訊息。
    func sendControl(_ message: ControlMessage, completion: (@Sendable (NWError?) -> Void)? = nil) {
        let data: Data
        do {
            data = try ControlMessageCoder.encode(message)
        } catch {
            completion?(.posix(.EINVAL))
            return
        }
        send(
            content: data,
            contentContext: WandDoNetwork.controlContext(),
            isComplete: true,
            completion: .contentProcessed { completion?($0) }
        )
    }

    /// 接收並解碼一則 Control 訊息。處理完需自行再次呼叫以繼續接收。
    func receiveControlMessage(completion: @escaping @Sendable (Result<ControlMessage, Error>) -> Void) {
        receiveMessage { data, _, _, error in
            if let error {
                completion(.failure(error))
                return
            }
            guard let data, !data.isEmpty else {
                completion(.failure(NWError.posix(.ECONNRESET)))
                return
            }
            completion(Result { try ControlMessageCoder.decode(data) })
        }
    }
}
