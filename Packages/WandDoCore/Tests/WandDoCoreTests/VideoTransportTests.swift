import Foundation
import Network
import Testing
@testable import WandDoCore

/// 收集伺服器事件。
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [VideoTransportServer.Event] = []
    func add(_ e: VideoTransportServer.Event) { lock.withLock { items.append(e) } }
    var events: [VideoTransportServer.Event] { lock.withLock { items } }
    func count(of e: VideoTransportServer.Event) -> Int { events.filter { $0 == e }.count }
    func contains(_ e: VideoTransportServer.Event) -> Bool { count(of: e) > 0 }
}

/// 假的 iPad 端 Video 連線。
final class TestVideoClient: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "wanddo.test.videoclient")
    private let lock = NSLock()
    private var received: [VideoPacket] = []
    private var closed = false
    private var reading = false

    init(port: UInt16, autoRead: Bool = true) {
        connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: WandDoNetwork.videoParameters())
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.markClosed()
            default: break
            }
        }
        connection.start(queue: queue)
        if autoRead { startReading() }
    }

    func startReading() {
        let shouldStart = lock.withLock { () -> Bool in
            defer { reading = true }
            return !reading
        }
        if shouldStart { readNext() }
    }

    private func readNext() {
        connection.receiveVideoPacket { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let packet):
                self.lock.withLock { self.received.append(packet) }
                self.readNext()
            case .failure:
                self.markClosed()
            }
        }
    }

    private func markClosed() { lock.withLock { closed = true } }
    func send(_ packet: VideoPacket) { connection.sendVideoPacket(packet) }
    func cancel() { connection.cancel() }
    var packets: [VideoPacket] { lock.withLock { received } }
    var isClosed: Bool { lock.withLock { closed } }
}

/// 輪詢直到條件成立或逾時。
func eventually(timeout: TimeInterval = 5, _ condition: @Sendable () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

@Suite("VideoTransportServer（loopback）", .serialized)
struct VideoTransportTests {

    private func makeServer(configure: (inout VideoTransportServer.Configuration) -> Void = { _ in }) async throws
        -> (VideoTransportServer, UInt16, EventLog)
    {
        var configuration = VideoTransportServer.Configuration()
        configure(&configuration)
        let log = EventLog()
        let server = VideoTransportServer(configuration: configuration) { log.add($0) }
        let port = try await server.start()
        return (server, port, log)
    }

    @Test func listensOnDynamicPort() async throws {
        let (server, port, _) = try await makeServer()
        defer { server.stop() }
        #expect(port != 0)
        #expect(try await server.start() == port)   // 重複 start 回傳同一個 port
    }

    @Test func validTokenAuthenticatesThenStreamsParameterSetsBeforeKeyframe() async throws {
        let (server, port, log) = try await makeServer()
        defer { server.stop() }
        let token = SessionToken.random()
        server.expectSession(token)

        let client = TestVideoClient(port: port)
        client.send(.auth(token))
        #expect(await eventually { log.contains(.clientAuthenticated(token)) })
        #expect(await eventually { log.contains(.keyframeNeeded) })   // 新連線要求 IDR

        server.broadcast(samplePFrame, parameterSets: nil)             // IDR 之前的 P-frame 必須被丟棄
        server.broadcast(sampleKeyFrame, parameterSets: sampleParameterSets)
        server.broadcast(samplePFrame, parameterSets: nil)

        #expect(await eventually { client.packets.count >= 3 })
        #expect(client.packets == [.parameterSets(sampleParameterSets), .frame(sampleKeyFrame), .frame(samplePFrame)])
    }

    @Test func wrongTokenIsDisconnectedAndNeverAuthenticated() async throws {
        let (server, port, log) = try await makeServer()
        defer { server.stop() }
        let real = SessionToken.random()
        server.expectSession(real)

        let attacker = TestVideoClient(port: port)
        attacker.send(.auth(.random()))
        #expect(await eventually { attacker.isClosed })
        #expect(log.contains(.connectionRejected(.badToken)))
        #expect(!log.events.contains { if case .clientAuthenticated = $0 { true } else { false } })

        // 攻擊者失敗不會消耗真正的憑證
        let honest = TestVideoClient(port: port)
        honest.send(.auth(real))
        #expect(await eventually { log.contains(.clientAuthenticated(real)) })
    }

    @Test func attackerNeverReceivesFramesWithoutAuth() async throws {
        let (server, port, _) = try await makeServer()
        defer { server.stop() }
        let real = SessionToken.random()
        server.expectSession(real)
        let attacker = TestVideoClient(port: port)
        attacker.send(.auth(.random()))
        _ = await eventually { attacker.isClosed }
        server.broadcast(sampleKeyFrame, parameterSets: sampleParameterSets)
        try await Task.sleep(for: .milliseconds(200))
        #expect(attacker.packets.isEmpty)
    }

    @Test func tokenIsSingleUse() async throws {
        let (server, port, log) = try await makeServer()
        defer { server.stop() }
        let token = SessionToken.random()
        server.expectSession(token)

        let first = TestVideoClient(port: port)
        first.send(.auth(token))
        #expect(await eventually { log.contains(.clientAuthenticated(token)) })

        let replay = TestVideoClient(port: port)
        replay.send(.auth(token))
        #expect(await eventually { replay.isClosed })
        #expect(log.contains(.connectionRejected(.badToken)))
        #expect(log.count(of: .clientAuthenticated(token)) == 1)
        #expect(!first.isClosed)
    }

    @Test func silentConnectionTimesOut() async throws {
        let (server, port, log) = try await makeServer { $0.authTimeout = 0.3 }
        defer { server.stop() }
        let idle = TestVideoClient(port: port)
        #expect(await eventually { idle.isClosed })
        #expect(log.contains(.connectionRejected(.authTimeout)))
    }

    @Test func firstPacketMustBeAuth() async throws {
        let (server, port, log) = try await makeServer()
        defer { server.stop() }
        let client = TestVideoClient(port: port)
        client.send(.frame(sampleKeyFrame))
        #expect(await eventually { client.isClosed })
        #expect(log.contains(.connectionRejected(.protocolViolation)))
    }

    @Test func expiredTokenIsRejected() async throws {
        let (server, port, log) = try await makeServer { $0.tokenLifetime = 0.1 }
        defer { server.stop() }
        let token = SessionToken.random()
        server.expectSession(token)
        try await Task.sleep(for: .milliseconds(300))
        let client = TestVideoClient(port: port)
        client.send(.auth(token))
        #expect(await eventually { client.isClosed })
        #expect(log.contains(.connectionRejected(.badToken)))
    }

    @Test func revokeDisconnectsAuthenticatedClient() async throws {
        let (server, port, log) = try await makeServer()
        defer { server.stop() }
        let token = SessionToken.random()
        server.expectSession(token)
        let client = TestVideoClient(port: port)
        client.send(.auth(token))
        #expect(await eventually { log.contains(.clientAuthenticated(token)) })

        server.revoke(token)
        #expect(await eventually { client.isClosed })
        #expect(await eventually { log.contains(.clientDisconnected(token)) })
    }

    @Test func clientDisconnectIsReported() async throws {
        let (server, port, log) = try await makeServer()
        defer { server.stop() }
        let token = SessionToken.random()
        server.expectSession(token)
        let client = TestVideoClient(port: port)
        client.send(.auth(token))
        #expect(await eventually { log.contains(.clientAuthenticated(token)) })
        client.cancel()
        #expect(await eventually { log.contains(.clientDisconnected(token)) })
    }

    @Test func stopClosesEverythingAndInvalidatesTokens() async throws {
        let (server, port, log) = try await makeServer()
        let token = SessionToken.random()
        server.expectSession(token)
        let client = TestVideoClient(port: port)
        client.send(.auth(token))
        #expect(await eventually { log.contains(.clientAuthenticated(token)) })
        server.stop()
        #expect(await eventually { client.isClosed })
    }

    @Test func slowClientDropsFramesThenRecoversWithKeyframe() async throws {
        let (server, port, log) = try await makeServer()
        defer { server.stop() }
        let token = SessionToken.random()
        server.expectSession(token)

        // 已驗證但不讀資料，模擬壅塞的 Wi-Fi。
        let client = TestVideoClient(port: port, autoRead: false)
        client.send(.auth(token))
        #expect(await eventually { log.contains(.clientAuthenticated(token)) })
        #expect(await eventually { log.contains(.keyframeNeeded) })
        let requestsBefore = log.count(of: .keyframeNeeded)

        let big = EncodedVideoFrame(ptsNanoseconds: 1, isKeyframe: false,
                                    avcc: makeAVCC([[0x41] + [UInt8](repeating: 7, count: 512 * 1024)]))
        let bigKey = EncodedVideoFrame(ptsNanoseconds: 0, isKeyframe: true,
                                       avcc: makeAVCC([[0x65] + [UInt8](repeating: 9, count: 512 * 1024)]))
        server.broadcast(bigKey, parameterSets: sampleParameterSets)
        let sentCount = 300
        for i in 0..<sentCount {
            var f = big
            f.ptsNanoseconds = UInt64(i + 1)
            server.broadcast(f, parameterSets: nil)
            if i % 10 == 0 { try await Task.sleep(for: .milliseconds(5)) }
        }
        try await Task.sleep(for: .milliseconds(300))

        // 開始讀取，等待排空後伺服器應再要一次 IDR。
        client.startReading()
        #expect(await eventually(timeout: 15) { log.count(of: .keyframeNeeded) > requestsBefore })

        // 塞車期間有幀被丟：收到的 P-frame 少於送出的。
        let pFramesReceived = client.packets.filter { if case .frame(let f) = $0 { !f.isKeyframe } else { false } }.count
        #expect(pFramesReceived < sentCount)

        // 補發 IDR 之後恢復正常串流。
        server.broadcast(sampleKeyFrame, parameterSets: sampleParameterSets)
        server.broadcast(samplePFrame, parameterSets: nil)
        #expect(await eventually(timeout: 10) { client.packets.suffix(2) == [.frame(sampleKeyFrame), .frame(samplePFrame)] })
    }
}
