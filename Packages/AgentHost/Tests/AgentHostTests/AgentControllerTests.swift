import AgentRuntime
import AgentServer
import AgentStore
import BridgeCore
import BridgeSecurity
import BridgeTestSupport
import Foundation
import Testing
@testable import AgentHost

@MainActor
func testDependencies(folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("host-\(UUID().uuidString)"),
                      identities: InMemoryIdentityStore = InMemoryIdentityStore(),
                      hardware: String? = "HW-1") -> AgentController.Dependencies {
    AgentController.Dependencies(
        folder: folder, identityStore: identities, identityLabel: "agent", storeKey: InMemoryStoreKey(Data(repeating: 5, count: 32)),
        clock: SystemClock(), environment: StaticSessionEnvironment(), audit: InMemoryAuditSink(),
        agentName: "Test Mac", agentVersion: "0.1.0", port: 0, advertise: false,
        addresses: { ["192.168.1.20"] }, hardwareUUID: { hardware })
}

@Suite("AgentController", .serialized)
@MainActor
struct AgentControllerTests {
    @Test func startsAndKeepsItsIdentity() async throws {
        let identities = InMemoryIdentityStore()
        let deps = testDependencies(identities: identities)
        let first = AgentController(dependencies: deps)
        await first.start()
        guard case let .on(port) = first.sharing else { Issue.record("not sharing: \(first.sharing)"); return }
        #expect(port > 0)
        let id = first.agentID
        let pin = first.agentPin
        await first.shutDown()

        let second = AgentController(dependencies: deps)
        await second.start()
        #expect(second.agentID == id && second.agentPin == pin, "same agent after a restart")
        #expect(second.identityRenewed == false)
        await second.shutDown()
    }

    @Test func pairingWindowCarriesALinkForThisMac() async throws {
        let controller = AgentController(dependencies: testDependencies())
        await controller.start()
        let window = try #require(await controller.beginPairing())
        let payload = try PairingPayload.parse(window.link)
        #expect(payload.agentID == controller.agentID)
        #expect(payload.agentPin == controller.agentPin)
        #expect(payload.hosts == ["192.168.1.20"])
        #expect(window.expiresAt.timeIntervalSinceNow > 290)
        controller.cancelPairing()
        #expect(controller.pairing == nil)
        await controller.shutDown()
    }

    @Test func pauseAndResume() async {
        let controller = AgentController(dependencies: testDependencies())
        await controller.start()
        await controller.pause()
        #expect(controller.sharing == .paused)
        #expect(await controller.beginPairing() == nil, "no pairing while paused")
        await controller.resume()
        if case .on = controller.sharing {} else { Issue.record("not resumed") }
        await controller.shutDown()
    }

    @Test func aDifferentMacGetsANewIdentityAndForgetsDevices() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("host-\(UUID().uuidString)")
        let identities = InMemoryIdentityStore()
        let original = AgentController(dependencies: testDependencies(folder: folder, identities: identities, hardware: "HW-1"))
        await original.start()
        let oldPin = original.agentPin
        await original.shutDown()

        let moved = AgentController(dependencies: testDependencies(folder: folder, identities: identities, hardware: "HW-2"))
        await moved.start()
        #expect(moved.identityRenewed)
        #expect(moved.agentPin != nil && moved.agentPin != oldPin)
        await moved.shutDown()
    }

    @Test func aTamperedDeviceListIsReported() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("host-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try VersionedStore<[DeviceRecord]>(name: "devices", folder: folder, schemaVersion: 1, signer: InMemoryStoreKey()).save([], revision: 1)
        let controller = AgentController(dependencies: testDependencies(folder: folder))
        await controller.start()
        #expect(controller.storeProblem?.contains("can't be trusted") == true)
        await controller.startFreshDeviceList()
        #expect(controller.storeProblem == nil)
        await controller.shutDown()
    }

    @Test func portInUseIsReported() async {
        let first = AgentController(dependencies: testDependencies())
        await first.start()
        guard case let .on(port) = first.sharing else { return }
        var deps = testDependencies()
        deps.port = port
        let second = AgentController(dependencies: deps)
        await second.start()
        if case .failed = second.sharing {} else { Issue.record("expected a failure, got \(second.sharing)") }
        await first.shutDown()
    }

    @Test func qrCodeRenders() throws {
        let image = try #require(QRCode.image(for: "macbridge://pair?v=1", scale: 4))
        #expect(image.width == image.height && image.width >= 21 * 4)
    }
}

@Suite("Session environment (4.17)", .serialized)
@MainActor
struct SessionEnvironmentTests {
    @Test func sleepAndWake() async {
        let environment = StaticSessionEnvironment()
        var deps = testDependencies()
        deps.environment = environment
        let controller = AgentController(dependencies: deps)
        await controller.start()
        await controller.environmentChanged(.willSleep)
        #expect(controller.sharing == .asleep)
        await controller.environmentChanged(.didWake)
        if case .on = controller.sharing {} else { Issue.record("not back on after wake: \(controller.sharing)") }
        await controller.shutDown()
    }

    @Test func anotherUserAtTheScreen() async {
        let environment = StaticSessionEnvironment(activeConsoleUser: false)
        var deps = testDependencies()
        deps.environment = environment
        let controller = AgentController(dependencies: deps)
        await controller.start()
        #expect(controller.sharing == .otherUser, "doesn't serve while another account is at the screen")
        environment.send(.userSwitchedIn)
        await controller.environmentChanged(.userSwitchedIn)
        if case .on = controller.sharing {} else { Issue.record("not on after switching back") }
        await controller.environmentChanged(.userSwitchedOut)
        #expect(controller.sharing == .otherUser)
        await controller.shutDown()
    }

    @Test func eventsArriveThroughTheStream() async {
        let environment = StaticSessionEnvironment()
        var deps = testDependencies()
        deps.environment = environment
        let controller = AgentController(dependencies: deps)
        await controller.start()
        environment.send(.willSleep)
        for _ in 0..<200 where controller.sharing != .asleep { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(controller.sharing == .asleep)
        await controller.shutDown()
    }

    @Test func lockedFlagReadsTheSessionKey() {
        #expect(MacSessionEnvironment.lockedFlag(in: ["CGSSessionScreenIsLocked": true]))
        #expect(!MacSessionEnvironment.lockedFlag(in: ["kCGSSessionOnConsoleKey": true]))
    }
}
