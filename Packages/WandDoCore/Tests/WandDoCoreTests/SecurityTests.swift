import CoreGraphics
import Foundation
import Testing
@testable import WandDoCore

private let knownID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
private let unknownID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!

private func hello(
    id: UUID, role: PeerRole = .pad, version: Int = WandDoConstants.protocolVersion, name: String = "iPad"
) -> ControlMessage {
    .hello(Handshake(protocolVersion: version, role: role, clientId: id, deviceName: name,
                     appVersion: "0.1", supportedCodecs: [.h264]))
}

private let hover = ControlMessage.hover(HoverEvent(phase: .moved, position: .zero, displayID: 1, timestamp: 1))
private let grab = ControlMessage.grab(GrabEvent(phase: .began, position: .zero, displayID: 1, timestamp: 1))
private let move = ControlMessage.action(ActionCommand(action: .snapLeft, timestamp: 1))
private let cast = ControlMessage.action(ActionCommand(action: .cast(toDisplay: 2), timestamp: 1))
private let keyframe = ControlMessage.requestKeyframe
private let handFrame = ControlMessage.remoteHandObservation(.empty)
private let allCommands = [hover, grab, move, cast, keyframe, handFrame]

private let trusting: @Sendable (UUID) -> Bool = { $0 == knownID }

@Suite("PeerAuthorizer")
struct PeerAuthorizerTests {

    @Test func commandClassification() {
        for c in allCommands { #expect(c.isPadCommand) }
        #expect(!ControlMessage.themeChanged(.arcaneDark).isPadCommand)
        #expect(!ControlMessage.videoOffer(VideoOffer(port: 1, sessionToken: .random(), displayId: 1, width: 2, height: 2, fps: 60)).isPadCommand)
        #expect(!hello(id: knownID).isPadCommand)
    }

    @Test func trustedDeviceIsAcceptedImmediately() {
        var auth = PeerAuthorizer()
        let out = auth.receive(hello(id: knownID), isTrusted: trusting)
        #expect(out.first == .reply(.accepted, reason: nil))
        #expect(out.contains { if case .trustEstablished = $0 { true } else { false } })
        #expect(auth.isTrusted)
    }

    @Test func unknownDeviceWaitsForApprovalAndRunsNothing() {
        var auth = PeerAuthorizer()
        let out = auth.receive(hello(id: unknownID, name: "新 iPad"), isTrusted: trusting)
        #expect(out.first == .reply(.pendingApproval, reason: nil))
        guard case .needsApproval(let h)? = out.last else { Issue.record("應要求核准"); return }
        #expect(h.deviceName == "新 iPad" && h.clientId == unknownID)
        #expect(!auth.isTrusted)
        #expect(!out.contains { if case .deliver = $0 { true } else { false } })
    }

    @Test(arguments: [hover, grab, move, cast, keyframe, handFrame])
    func commandBeforeHelloIsDroppedAndDisconnects(command: ControlMessage) {
        var auth = PeerAuthorizer()
        let out = auth.receive(command, isTrusted: trusting)
        #expect(out == [.dropped(.commandBeforeHandshake), .disconnect])
        #expect(!auth.isTrusted)
    }

    @Test(arguments: [hover, grab, move, cast, keyframe, handFrame])
    func commandWhilePendingNeverDelivers(command: ControlMessage) {
        var auth = PeerAuthorizer()
        _ = auth.receive(hello(id: unknownID), isTrusted: trusting)
        let out = auth.receive(command, isTrusted: trusting)
        #expect(out == [.dropped(.commandBeforeApproval), .disconnect])
        #expect(!auth.isTrusted)
        // 連線已被拒絕，之後即使使用者按了核准也不會生效
        #expect(auth.approve().isEmpty)
        #expect(auth.receive(command, isTrusted: trusting) == [.dropped(.commandAfterRejection)])
    }

    @Test func approvalPersistsThenDeliversCommands() {
        var auth = PeerAuthorizer()
        _ = auth.receive(hello(id: unknownID), isTrusted: trusting)
        let approved = auth.approve()
        #expect(approved.contains { if case .persistTrust = $0 { true } else { false } })
        #expect(approved.contains(.reply(.accepted, reason: nil)))
        #expect(auth.isTrusted)
        for c in allCommands {
            #expect(auth.receive(c, isTrusted: trusting) == [.deliver(c)])
        }
    }

    @Test func rejectClosesAndBlocksEverything() {
        var auth = PeerAuthorizer()
        _ = auth.receive(hello(id: unknownID), isTrusted: trusting)
        #expect(auth.reject(reason: "使用者拒絕") == [.reply(.rejected, reason: "使用者拒絕"), .disconnect])
        #expect(auth.state == .rejected)
        #expect(auth.receive(move, isTrusted: trusting) == [.dropped(.commandAfterRejection)])
        #expect(auth.approve().isEmpty)
    }

    @Test func rejectOnlyAppliesWhilePending() {
        var auth = PeerAuthorizer()
        #expect(auth.reject(reason: "x").isEmpty)
        _ = auth.receive(hello(id: knownID), isTrusted: trusting)
        #expect(auth.reject(reason: "x").isEmpty)
        #expect(auth.isTrusted)
    }

    @Test func wrongVersionOrRoleIsRejected() {
        var v = PeerAuthorizer()
        let out = v.receive(hello(id: knownID, version: 99), isTrusted: trusting)
        #expect(out.contains(.dropped(.unsupportedVersion)) && out.contains(.disconnect))
        #expect(out.contains { if case .reply(.rejected, _) = $0 { true } else { false } })

        var r = PeerAuthorizer()
        let out2 = r.receive(hello(id: knownID, role: .mac), isTrusted: trusting)
        #expect(out2.contains(.dropped(.invalidRole)) && out2.contains(.disconnect))
        #expect(!r.isTrusted)
    }

    @Test func trustedPeerCannotSendMacOnlyMessagesOrSecondHello() {
        var auth = PeerAuthorizer()
        _ = auth.receive(hello(id: knownID), isTrusted: trusting)
        #expect(auth.receive(.themeChanged(.starlightFantasy), isTrusted: trusting) == [.dropped(.unexpectedMessage)])
        // Pad 不能自己塞 videoOffer（那是 Mac 發給 Pad 的）
        let offer = ControlMessage.videoOffer(VideoOffer(port: 1, sessionToken: .random(), displayId: 1, width: 2, height: 2, fps: 60))
        #expect(auth.receive(offer, isTrusted: trusting) == [.dropped(.unexpectedMessage)])
        // 鎖定狀態只能由 Mac 發出；Pad 不能偽造
        #expect(auth.receive(.lockState(LockState(isLocked: true, appName: "x")), isTrusted: trusting) == [.dropped(.unexpectedMessage)])
        #expect(auth.receive(hello(id: unknownID), isTrusted: trusting) == [.dropped(.duplicateHello)])
        #expect(auth.isTrusted)
    }

    @Test func nonCommandBeforeHelloAlsoDisconnects() {
        var auth = PeerAuthorizer()
        #expect(auth.receive(.themeChanged(.arcaneDark), isTrusted: trusting) == [.dropped(.unexpectedMessage), .disconnect])
    }
}

@Suite("TrustedDeviceStore")
struct TrustedDeviceStoreTests {

    private func makeStore() throws -> (TrustedDeviceStore, () -> Void) {
        let suite = "wanddo.tests.trust.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (TrustedDeviceStore(defaults: defaults), { defaults.removePersistentDomain(forName: suite) })
    }

    @Test func trustLookupRenameForget() throws {
        let (store, cleanup) = try makeStore()
        defer { cleanup() }
        #expect(store.all().isEmpty)
        #expect(!store.isTrusted(clientId: knownID))

        store.trust(TrustedDevice(clientId: knownID, deviceName: "iPad A"))
        #expect(store.isTrusted(clientId: knownID))
        #expect(!store.isTrusted(clientId: unknownID))

        store.trust(TrustedDevice(clientId: knownID, deviceName: "iPad A2"))   // 以 clientId 去重
        #expect(store.all().count == 1)

        store.updateName("我的 iPad Pro", for: knownID)
        #expect(store.all().first?.deviceName == "我的 iPad Pro")
        store.updateName("不存在", for: unknownID)
        #expect(store.all().count == 1)

        store.forget(clientId: knownID)
        #expect(store.all().isEmpty)
    }

    @Test func persistsAcrossInstances() throws {
        let suite = "wanddo.tests.trust.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        TrustedDeviceStore(defaults: defaults).trust(TrustedDevice(clientId: knownID, deviceName: "iPad"))
        #expect(TrustedDeviceStore(defaults: defaults).isTrusted(clientId: knownID))
        TrustedDeviceStore(defaults: defaults).removeAll()
        #expect(TrustedDeviceStore(defaults: defaults).all().isEmpty)
    }
}

@Suite("WindowActionPlanner")
struct WindowActionPlannerTests {
    private let main = DisplayInfo(
        id: 1, name: "Main", bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080),
        visibleBounds: CGRect(x: 0, y: 25, width: 1920, height: 1055), backingScale: 2, isPrimary: true)
    private let ipad = DisplayInfo(
        id: 2, name: "iPad", bounds: CGRect(x: -1180, y: 0, width: 1180, height: 820),
        visibleBounds: CGRect(x: -1180, y: 0, width: 1180, height: 820), backingScale: 2, isPrimary: false)

    @Test func snapUsesWindowsOwnDisplayVisibleBounds() {
        let window = CGRect(x: 300, y: 200, width: 800, height: 600)
        let plan = WindowActionPlanner.plan(action: .snapRight, windowFrame: window, displays: [main, ipad])
        #expect(plan == .move(WindowMovePlan(
            desiredFrame: CGRect(x: 960, y: 25, width: 960, height: 1055), targetBounds: main.visibleBounds)))
    }

    @Test func snapOnNegativeCoordinateDisplay() {
        let window = CGRect(x: -900, y: 100, width: 500, height: 400)
        guard case .move(let plan)? = WindowActionPlanner.plan(action: .snapLeft, windowFrame: window, displays: [main, ipad])
        else { Issue.record("應產生 move"); return }
        #expect(plan.finalFrame == CGRect(x: -1180, y: 0, width: 590, height: 820))
    }

    @Test func castMovesAcrossDisplaysWithShrinkFirst() {
        let big = CGRect(x: 100, y: 100, width: 1600, height: 1000)  // 比 iPad 大
        guard case .move(let plan)? = WindowActionPlanner.plan(action: .cast(toDisplay: 2), windowFrame: big, displays: [main, ipad])
        else { Issue.record("應產生 move"); return }
        #expect(plan.finalFrame == ipad.visibleBounds)
        #expect(plan.steps.first == .setSize(CGSize(width: 1180, height: 820)))
    }

    @Test func castToSameOrUnknownDisplayIsNil() {
        let w = CGRect(x: 100, y: 100, width: 400, height: 300)
        #expect(WindowActionPlanner.plan(action: .cast(toDisplay: 1), windowFrame: w, displays: [main, ipad]) == nil)
        #expect(WindowActionPlanner.plan(action: .cast(toDisplay: 9), windowFrame: w, displays: [main, ipad]) == nil)
    }

    @Test func minimizeAndNoDisplays() {
        let w = CGRect(x: 0, y: 0, width: 100, height: 100)
        #expect(WindowActionPlanner.plan(action: .minimize, windowFrame: w, displays: [main]) == .minimize)
        #expect(WindowActionPlanner.plan(action: .maximize, windowFrame: w, displays: []) == nil)
    }
}
