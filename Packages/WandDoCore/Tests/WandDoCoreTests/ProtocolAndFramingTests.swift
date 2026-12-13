import CoreGraphics
import Foundation
import Network
import Testing
@testable import WandDoCore

@Suite("ControlMessage")
struct ControlMessageTests {

    private static let display = DisplayInfo(
        id: 5, name: "BetterDisplay 虛擬螢幕",
        bounds: CGRect(x: -1180, y: -100, width: 1180, height: 820),
        visibleBounds: CGRect(x: -1180, y: -75, width: 1180, height: 795),
        backingScale: 2, isPrimary: false)

    static let samples: [ControlMessage] = [
        .hello(Handshake(role: .pad, clientId: UUID(uuidString: "5B1C2D3E-0000-4000-8000-000000000001")!, deviceName: "iPad Pro", appVersion: "0.1.0", supportedCodecs: [.hevc, .h264])),
        .helloAck(HandshakeAck(status: .accepted, theme: .starlightFantasy, streamedDisplayID: 5, codec: .h264)),
        .helloAck(HandshakeAck(status: .pendingApproval, theme: .arcaneDark)),
        .helloAck(HandshakeAck(status: .rejected, reason: "版本不符", theme: .arcaneDark)),
        .displaySnapshot(DisplaySnapshot(sequence: 3, displays: [display], streamedDisplayID: 5)),
        .windowSnapshot(WindowSnapshot(sequence: 9, windows: [
            WindowInfo(id: 42, pid: 321, ownerName: "Safari", title: "WandDo", frame: CGRect(x: 10, y: 20, width: 800, height: 600), displayID: 5),
        ])),
        .hover(HoverEvent(phase: .moved, position: CGPoint(x: -500, y: 20), displayID: 5, hoverDistance: 0.4, timestamp: 12.5)),
        .grab(GrabEvent(phase: .began, position: CGPoint(x: 1, y: 2), displayID: 5, windowID: 42, timestamp: 13)),
        .action(ActionCommand(action: .cast(toDisplay: 1), windowID: 42, timestamp: 14)),
        .action(ActionCommand(action: .snapLeft, timestamp: 15)),
        .themeChanged(.starlightFantasy),
        .videoOffer(VideoOffer(port: 53124, sessionToken: SessionToken(bytes: Data((0..<16).map(UInt8.init)))!,
                               displayId: 5, width: 2360, height: 1640, fps: 60, codec: .h264)),
        .requestKeyframe,
        .grab(GrabEvent(phase: .began, position: nil, displayID: 5, timestamp: 20)),   // 筆在空中、沒有座標
        .lockState(LockState(isLocked: true, appName: "Safari", windowTitle: "WandDo")),
        .lockState(LockState(isLocked: false, message: "需要輔助使用權限", needsAccessibilityPermission: true)),
        .lockState(LockState(isLocked: false, completedAction: .cast(toDisplay: 2))),
        .remoteHandObservation(RemoteHandObservation(hands: [
            HandObservation(chirality: .left, posture: .pinch, pointTip: CGPoint(x: 0.3, y: 0.4), pinchPoint: CGPoint(x: 0.31, y: 0.41),
                            palmCenter: CGPoint(x: 0.3, y: 0.55), confidence: 0.87),
            HandObservation(chirality: nil, posture: .threeFingers, pointTip: CGPoint(x: 0.7, y: 0.3), pinchPoint: CGPoint(x: 0.7, y: 0.32),
                            palmCenter: CGPoint(x: 0.7, y: 0.5), confidence: 0.6),
        ])),
        .remoteHandObservation(.init(hands: [], face: FaceSummary(count: 1, area: 0.08, yawDegrees: -12), aspectRatio: 0.75)),
        .remoteHandObservation(.init(hands: [hand(.pinch)], face: FaceSummary(count: 0, area: 0), aspectRatio: 4.0 / 3)),
        .remoteHandObservation(.empty),
    ]

    @Test(arguments: samples)
    func jsonRoundTrip(message: ControlMessage) throws {
        let data = try ControlMessageCoder.encode(message)
        #expect(try ControlMessageCoder.decode(data) == message)
    }

    @Test func wireFormatUsesTypeAndPayload() throws {
        let data = try ControlMessageCoder.encode(.themeChanged(.arcaneDark))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["type"] as? String == "themeChanged")
        #expect(object["payload"] as? String == "arcaneDark")
    }

    @Test func videoOfferWireFormat() throws {
        let offer = VideoOffer(port: 1234, sessionToken: SessionToken(bytes: Data(repeating: 0xAB, count: 16))!,
                               displayId: 7, width: 1920, height: 1080, fps: 60)
        let data = try ControlMessageCoder.encode(.videoOffer(offer))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let payload = try #require(object["payload"] as? [String: Any])
        #expect(object["type"] as? String == "videoOffer")
        #expect(payload["port"] as? Int == 1234)
        #expect(payload["displayId"] as? Int == 7)
        #expect(payload["width"] as? Int == 1920 && payload["height"] as? Int == 1080 && payload["fps"] as? Int == 60)
        #expect(payload["sessionToken"] as? String == Data(repeating: 0xAB, count: 16).base64EncodedString())
    }

    @Test func airSqueezeGrabOmitsPosition() throws {
        let data = try ControlMessageCoder.encode(.grab(GrabEvent(phase: .began, position: nil, displayID: 3, timestamp: 1)))
        let payload = try #require((JSONSerialization.jsonObject(with: data) as? [String: Any])?["payload"] as? [String: Any])
        #expect(payload["position"] == nil)
        if case .grab(let decoded) = try ControlMessageCoder.decode(data) { #expect(decoded.position == nil) } else { Issue.record("應解成 grab") }
    }

    @Test func lockStateToleratesMissingOptionalFields() throws {
        let minimal = Data(#"{"type":"lockState","payload":{"isLocked":true}}"#.utf8)
        #expect(try ControlMessageCoder.decode(minimal) == .lockState(LockState(isLocked: true)))

        let partial = Data(#"{"type":"lockState","payload":{"isLocked":false,"appName":"Safari","completedAction":{"snapLeft":{}}}}"#.utf8)
        #expect(try ControlMessageCoder.decode(partial) == .lockState(LockState(isLocked: false, appName: "Safari", completedAction: .snapLeft)))

        // isLocked 仍是必要的
        let broken = Data(#"{"type":"lockState","payload":{"appName":"Safari"}}"#.utf8)
        #expect(throws: DecodingError.self) { try ControlMessageCoder.decode(broken) }
    }

    @Test func remoteHandObservationCarriesOnlyLightweightKeypointSummary() throws {
        let frame = RemoteHandObservation(hands: [
            HandObservation(chirality: .right, posture: .point, pointTip: CGPoint(x: 0.5, y: 0.4), pinchPoint: CGPoint(x: 0.5, y: 0.42),
                            palmCenter: CGPoint(x: 0.5, y: 0.6), confidence: 0.9),
        ])
        let data = try ControlMessageCoder.encode(.remoteHandObservation(frame))
        #expect(data.count < 400)   // 一幀只有幾百 bytes，沒有影像
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["type"] as? String == "remoteHandObservation")
        let hands = try #require((object["payload"] as? [String: Any])?["hands"] as? [[String: Any]])
        #expect(hands.count == 1)
        #expect(hands[0]["chirality"] as? String == "right")
        #expect(hands[0]["posture"] as? String == "point")
        #expect(hands[0]["confidence"] != nil)
        // 除了這些欄位之外，沒有任何東西
        #expect(Set(hands[0].keys) == ["chirality", "posture", "pointTip", "pinchPoint", "palmCenter", "confidence"])
    }

    @Test func requestKeyframeHasNoPayload() throws {
        let data = try ControlMessageCoder.encode(.requestKeyframe)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["type"] as? String == "requestKeyframe")
        #expect(object["payload"] == nil)
    }

    @Test func unknownTypeFailsToDecode() {
        let json = Data(#"{"type":"teleport","payload":{}}"#.utf8)
        #expect(throws: DecodingError.self) { try ControlMessageCoder.decode(json) }
    }

    @Test func unknownThemeFailsToDecode() {
        let json = Data(#"{"type":"themeChanged","payload":"neon"}"#.utf8)
        #expect(throws: DecodingError.self) { try ControlMessageCoder.decode(json) }
    }
}

@Suite("LengthPrefixCodec")
struct LengthPrefixCodecTests {

    @Test func headerIsBigEndian() throws {
        let h = try LengthPrefixCodec.header(forPayloadLength: 0x0102_0304 & 0x00FF_FFFF)
        #expect(Array(h) == [0x00, 0x02, 0x03, 0x04])
        #expect(Array(try LengthPrefixCodec.header(forPayloadLength: 5)) == [0, 0, 0, 5])
    }

    @Test func rejectsZeroAndOversizedLengths() {
        #expect(throws: LengthPrefixError.self) { try LengthPrefixCodec.header(forPayloadLength: 0) }
        #expect(throws: LengthPrefixError.self) { try LengthPrefixCodec.header(forPayloadLength: LengthPrefixCodec.maxPayloadLength + 1) }
        #expect(throws: LengthPrefixError.self) { try LengthPrefixCodec.encode(Data()) }
        #expect((try? LengthPrefixCodec.header(forPayloadLength: LengthPrefixCodec.maxPayloadLength)) != nil)
    }

    @Test func decoderHandlesSplitAndCoalescedChunks() throws {
        let a = Data("hello".utf8), b = Data("魔法光球".utf8), c = Data("x".utf8)
        let stream = try [a, b, c].reduce(into: Data()) { $0.append(try LengthPrefixCodec.encode($1)) }

        // 一次全給
        var whole = LengthPrefixDecoder()
        #expect(try whole.append(stream) == [a, b, c])

        // 逐位元組餵入
        var bytewise = LengthPrefixDecoder()
        var out: [Data] = []
        for byte in stream { out += try bytewise.append(Data([byte])) }
        #expect(out == [a, b, c])

        // 不規則切分
        var uneven = LengthPrefixDecoder()
        var out2: [Data] = []
        for range in [0..<3, 3..<9, 9..<(stream.count - 1), (stream.count - 1)..<stream.count] {
            out2 += try uneven.append(stream.subdata(in: range))
        }
        #expect(out2 == [a, b, c])
    }

    @Test func decoderThrowsOnInvalidHeader() {
        var decoder = LengthPrefixDecoder()
        #expect(throws: LengthPrefixError.self) { try decoder.append(Data([0, 0, 0, 0])) }
        var huge = LengthPrefixDecoder()
        #expect(throws: LengthPrefixError.self) { try huge.append(Data([0xFF, 0xFF, 0xFF, 0xFF])) }
    }

    @Test func decoderWaitsForIncompletePayload() throws {
        var decoder = LengthPrefixDecoder()
        let framed = try LengthPrefixCodec.encode(Data("abcdef".utf8))
        #expect(try decoder.append(framed.prefix(6)).isEmpty)
        #expect(try decoder.append(framed.dropFirst(6)) == [Data("abcdef".utf8)])
    }
}

@Suite("NWProtocolFramer 迴圈測試", .serialized)
struct FramerLoopbackTests {

    @Test func parametersEnableLowLatencyAndPeerToPeer() {
        let p = WandDoNetwork.controlParameters()
        #expect(p.includePeerToPeer)
        #expect(p.defaultProtocolStack.applicationProtocols.contains { $0 is NWProtocolFramer.Options })
        #expect(WandDoNetwork.videoParameters().includePeerToPeer)
        #expect(WandDoNetwork.videoParameters().defaultProtocolStack.applicationProtocols.contains { $0 is NWProtocolFramer.Options })
        let videoTCP = WandDoNetwork.videoParameters().defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options
        #expect(videoTCP?.noDelay == true)
        let tcp = p.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options
        #expect(tcp?.noDelay == true)
    }

    @Test func messagesSurviveRealFramerOverLoopback() async throws {
        let expected = ControlMessageTests.samples
        let queue = DispatchQueue(label: "wanddo.test.framer")

        let listener = try NWListener(using: WandDoNetwork.controlParameters(), on: .any)
        let (received, receivedContinuation) = AsyncStream<ControlMessage>.makeStream()
        let (ports, portContinuation) = AsyncStream<NWEndpoint.Port>.makeStream()

        listener.stateUpdateHandler = { state in
            if case .ready = state, let port = listener.port { portContinuation.yield(port) }
        }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            @Sendable func loop() {
                connection.receiveControlMessage { result in
                    switch result {
                    case .success(let message):
                        receivedContinuation.yield(message)
                        loop()
                    case .failure:
                        receivedContinuation.finish()
                    }
                }
            }
            loop()
        }
        listener.start(queue: queue)
        defer { listener.cancel() }

        var port: NWEndpoint.Port?
        for await p in ports { port = p; break }
        let target = try #require(port)

        let client = NWConnection(host: "127.0.0.1", port: target, using: WandDoNetwork.controlParameters())
        client.start(queue: queue)
        defer { client.cancel() }
        for message in expected { client.sendControl(message) }

        let got = try await withThrowingTaskGroup(of: [ControlMessage].self) { group in
            group.addTask {
                var items: [ControlMessage] = []
                for await m in received {
                    items.append(m)
                    if items.count == expected.count { break }
                }
                return items
            }
            group.addTask {
                try await Task.sleep(for: .seconds(10))
                throw CancellationError()
            }
            let first = try await group.next() ?? []
            group.cancelAll()
            return first
        }
        #expect(got == expected)
    }
}
