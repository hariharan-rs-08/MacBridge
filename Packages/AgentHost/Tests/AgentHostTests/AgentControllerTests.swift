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
        await first.trustCurrentNetwork()
        guard case let .on(port) = first.sharing else { Issue.record("not sharing: \(first.sharing)"); return }
        #expect(port > 0)
        let id = first.agentID
        let pin = first.agentPin
        await first.shutDown()

        let second = AgentController(dependencies: deps)
        await second.start()
        await second.trustCurrentNetwork()
        #expect(second.agentID == id && second.agentPin == pin, "same agent after a restart")
        #expect(second.identityRenewed == false)
        await second.shutDown()
    }

    @Test func pairingWindowCarriesALinkForThisMac() async throws {
        let controller = AgentController(dependencies: testDependencies())
        await controller.start()
        await controller.trustCurrentNetwork()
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
        await controller.trustCurrentNetwork()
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
        await original.trustCurrentNetwork()
        let oldPin = original.agentPin
        await original.shutDown()

        let moved = AgentController(dependencies: testDependencies(folder: folder, identities: identities, hardware: "HW-2"))
        await moved.start()
        await moved.trustCurrentNetwork()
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
        await controller.trustCurrentNetwork()
        #expect(controller.storeProblem?.contains("can't be trusted") == true)
        await controller.startFreshDeviceList()
        #expect(controller.storeProblem == nil)
        await controller.shutDown()
    }

    @Test func portInUseIsReported() async {
        let first = AgentController(dependencies: testDependencies())
        await first.start()
        await first.trustCurrentNetwork()
        guard case let .on(port) = first.sharing else { return }
        var deps = testDependencies()
        deps.port = port
        let second = AgentController(dependencies: deps)
        await second.start()
        await second.trustCurrentNetwork()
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
        await controller.trustCurrentNetwork()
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
        await controller.trustCurrentNetwork()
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
        await controller.trustCurrentNetwork()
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

@Suite("Trusted networks (ADR-019)", .serialized)
@MainActor
struct TrustedNetworkTests {
    func controller(_ networks: FixedNetworkProvider, folder: URL? = nil) -> AgentController {
        var deps = folder.map { testDependencies(folder: $0) } ?? testDependencies()
        deps.networks = networks
        return AgentController(dependencies: deps)
    }

    @Test func nothingListensOnAnUntrustedNetwork() async {
        let mac = controller(FixedNetworkProvider(FixedNetworkProvider.home))
        await mac.start()
        #expect(mac.sharing == .untrustedNetwork)
        #expect(mac.server?.networkPort == nil, "nothing listens on the network")
        #expect(mac.server?.loopbackPort != nil, "USB pipes still work (docs 7.4)")
        await mac.trustCurrentNetwork()
        if case .on = mac.sharing {} else { Issue.record("trusting should start sharing") }
        #expect(mac.currentTrustedNetwork?.label.hasPrefix("Wi-Fi network") == true)
        await mac.shutDown()
    }

    @Test func pairingTrustsTheCurrentNetwork() async {
        let mac = controller(FixedNetworkProvider(FixedNetworkProvider.home))
        await mac.start()
        #expect(await mac.beginPairing() != nil)
        #expect(mac.trust?.networks.count == 1)
        await mac.shutDown()
    }

    @Test func movingNetworksStopsAndStartsSharing() async {
        let networks = FixedNetworkProvider(FixedNetworkProvider.home)
        let mac = controller(networks)
        await mac.start()
        await mac.trustCurrentNetwork()
        networks.move(to: FixedNetworkProvider.cafe)
        await mac.networkChanged()
        #expect(mac.sharing == .untrustedNetwork)
        networks.move(to: nil)
        await mac.networkChanged()
        #expect(mac.sharing == .offline)
        networks.move(to: FixedNetworkProvider.home)
        await mac.networkChanged()
        if case .on = mac.sharing {} else { Issue.record("back home should share again") }
        await mac.shutDown()
    }

    @Test func changesArriveThroughTheStream() async {
        let networks = FixedNetworkProvider(FixedNetworkProvider.home)
        let mac = controller(networks)
        await mac.start()
        await mac.trustCurrentNetwork()
        networks.move(to: FixedNetworkProvider.cafe)
        for _ in 0..<200 where mac.sharing != .untrustedNetwork { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(mac.sharing == .untrustedNetwork)
        await mac.shutDown()
    }

    @Test func trustSurvivesARestartAndCanBeRemoved() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trust-\(UUID().uuidString)")
        let first = controller(FixedNetworkProvider(FixedNetworkProvider.home), folder: folder)
        await first.start()
        await first.trustCurrentNetwork()
        first.renameTrustedNetwork(try #require(first.currentTrustedNetwork).fingerprint, to: "  Home  ")
        await first.shutDown()

        let second = controller(FixedNetworkProvider(FixedNetworkProvider.home), folder: folder)
        await second.start()
        if case .on = second.sharing {} else { Issue.record("trusted network should be remembered") }
        #expect(second.currentTrustedNetwork?.label == "Home")
        await second.removeTrustedNetwork(try #require(second.currentTrustedNetwork).fingerprint)
        #expect(second.sharing == .untrustedNetwork)
        await second.shutDown()
    }

    @Test func shareOnEveryNetwork() async {
        let networks = FixedNetworkProvider(FixedNetworkProvider.cafe)
        let mac = controller(networks)
        await mac.start()
        #expect(mac.sharing == .untrustedNetwork)
        await mac.setShareOnEveryNetwork(true)
        if case .on = mac.sharing {} else { Issue.record("every network should share") }
        await mac.shutDown()
    }

    @Test func fingerprintsAreSaltedAndStable() {
        let a = NetworkTrust.fresh(), b = NetworkTrust.fresh()
        let home = FixedNetworkProvider.home
        #expect(home.fingerprint(salt: a.salt) == home.fingerprint(salt: a.salt))
        #expect(home.fingerprint(salt: a.salt) != home.fingerprint(salt: b.salt), "salted per Mac")
        #expect(home.fingerprint(salt: a.salt) != FixedNetworkProvider.cafe.fingerprint(salt: a.salt))
        var unsure = home
        unsure.routerAddress = nil
        #expect(!unsure.certain && unsure.fingerprint(salt: a.salt) != home.fingerprint(salt: a.salt))
    }

    @Test func systemProviderReadsThisMac() async {
        // Smoke test: on a machine with a default route this finds it; never crashes.
        let network = await SystemNetworkProvider().current()
        if let network { #expect(!network.interfaceName.isEmpty && !network.subnet.isEmpty) }
    }
}

@Suite("Diagnostics", .serialized)
@MainActor
struct DiagnosticsTests {
    @Test func reportHasStateAndNoSecrets() async throws {
        let controller = AgentController(dependencies: testDependencies())
        await controller.start()
        await controller.trustCurrentNetwork()
        let window = try #require(await controller.beginPairing())
        let report = await AgentDiagnostics.report(controller, appVersion: "0.1.0")
        #expect(report.contains("MacBridge for Mac 0.1.0"))
        #expect(report.contains("Sharing: on"))
        #expect(!report.contains(window.link), "no pairing link")
        #expect(!report.contains(controller.agentPin!.rawValue), "pin shortened")
        #expect(report.contains("Log (last hour):"))
        await controller.shutDown()
    }
}
