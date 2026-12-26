import AgentCapabilities
import AgentCatalog
import AgentHost
import AgentMonitoring
import AgentRuntime
import AgentStore
import BridgeCore
import BridgeProtocol
import BridgeSecurity
import BridgeTestSupport
import CompanionHost
import CompanionRenderer
import Foundation
import Testing
@testable import CompanionSession

/// Phase 3 end to end (FR-06, FR-07, docs 6.6, 6.7): both apps' models,
/// a fake Mac system behind the real handlers.
@Suite("Control deck end to end", .serialized)
@MainActor
struct ControlDeckTests {
    struct Setup {
        let mac: AgentController
        let phone: CompanionController
        let system: FakeSystemControls
        let deviceID: UUID
    }

    func setUp(grants: [PermissionID]) async throws -> Setup {
        let system = FakeSystemControls()
        let mac = AgentController(dependencies: AgentController.Dependencies(
            folder: FileManager.default.temporaryDirectory.appendingPathComponent("deck-\(UUID().uuidString)"),
            identityStore: InMemoryIdentityStore(), identityLabel: "agent",
            storeKey: InMemoryStoreKey(Data(repeating: 8, count: 32)), clock: SystemClock(),
            environment: StaticSessionEnvironment(), audit: InMemoryAuditSink(), agentName: "Studio Mac",
            agentVersion: "0.1.0", port: 0, advertise: false, addresses: { ["192.168.1.20"] }, hardwareUUID: { "HW" }))
        let settings = ControlSettings(launchableApps: ["com.apple.Notes"], shortcuts: ["Start focus"])
        let controls = ControlsHandler(controls: system, settings: { settings }, selfBundleID: "com.macbridge")
        let state = StateHub()
        await state.add(controls)
        mac.register(controls)
        mac.register(state)
        mac.register(try CatalogHandler(widgets: ControlWidgets.all))
        await mac.start()
        await mac.trustCurrentNetwork()

        let identities = InMemoryIdentityStore(order: [.device])
        let phone = CompanionController(dependencies: CompanionController.Dependencies(
            macs: InMemoryPairedMacStore(),
            identity: { try identities.load(label: "d") ?? identities.create(label: "d", commonName: "T", preferSecureEnclave: true) },
            device: DeviceInfo(name: "Hari's iPhone", platform: "iOS", model: "iPhone18,2"),
            appVersion: "0.1.0", policy: Companion.fastPolicy, settings: Companion.fastSettings, discovery: false).withTemporaryCache())
        let window = try #require(await mac.beginPairing())
        var payload = try PairingPayload.parse(window.link)
        payload.hosts = ["127.0.0.1"]
        phone.handleScannedPayloadForTesting(payload)
        #expect(await eventually { await MainActor.run { !mac.pendingApprovals.isEmpty } })
        await mac.approve(mac.pendingApprovals[0].id)
        #expect(await eventually { await MainActor.run { phone.screen == .mac(.connected(.wifi)) } })
        let deviceID = try #require(mac.devices.first?.id)
        for grant in grants { await mac.setGrant(grant, true, for: deviceID) }
        // The session restarts with the new grants; wait for state to arrive.
        if grants.contains(.mediaControl) {
            #expect(await eventually(8) { await MainActor.run {
                phone.widgets.state(for: "audio.volume") == .number(50) && phone.widgets.isAvailable("audio.setVolume")
            } })
        }
        return Setup(mac: mac, phone: phone, system: system, deviceID: deviceID)
    }

    @Test func mediaControlsDriveTheMacAndShowItsState() async throws {
        let s = try await setUp(grants: [.mediaControl])
        #expect(s.phone.widgets.widgets.map(\.id) == ["media.controls", "audio.output", "media.apps", "shortcuts.list", "apps.launcher", "apps.running"])
        #expect(s.phone.widgets.state(for: "audio.muted") == .bool(false))
        #expect(s.phone.widgets.state(for: "audio.outputs")?.rows?.count == 2)

        s.phone.widgets.perform(ActionRef(op: "audio.setVolume", params: ["value": .controlValue]), controlValue: .number(30), row: nil)
        #expect(await eventually { s.system.calls.contains("volume 30") })
        #expect(await eventually { await MainActor.run { s.phone.widgets.state(for: "audio.volume") == .number(30) } }, "the Mac's confirmed state comes back")

        s.phone.widgets.perform(ActionRef(op: "media.key", params: ["key": .string("next")]), controlValue: nil, row: nil)
        #expect(await eventually { s.system.calls.contains("key next") })
        // Not granted: the launcher's action is disabled on the phone.
        #expect(!s.phone.widgets.isAvailable("apps.launch"))
        await s.phone.forgetMac()
        await s.mac.shutDown()
    }

    @Test func quittingNeedsConfirmationOnThePhone() async throws {
        let s = try await setUp(grants: [.processesSignal])
        #expect(await eventually { await MainActor.run { s.phone.widgets.collection(for: "apps.running").count == 1 } })
        let row = try #require(s.phone.widgets.collection(for: "apps.running").first)
        let quit = ActionRef(op: "processes.quit", params: ["bundleID": .string("$item.id")])
        s.phone.widgets.perform(quit, controlValue: nil, row: row)
        #expect(s.phone.widgets.confirmationRequest?.title == "Quit “Safari” on Studio Mac?")
        #expect(s.system.calls.isEmpty, "nothing happens before the confirmation")
        s.phone.widgets.confirm()
        #expect(await eventually { s.system.calls == ["quit com.apple.Safari force=false"] })
        await s.phone.forgetMac()
        await s.mac.shutDown()
    }

    @Test func unlistedAppsAndShortcutsAreRefused() async throws {
        let s = try await setUp(grants: [.applicationsLaunch, .shortcutsExecute])
        #expect(await eventually(8) { await MainActor.run { s.phone.widgets.isAvailable("apps.launch") && s.phone.widgets.isAvailable("shortcuts.run") } })
        s.phone.widgets.perform(ActionRef(op: "apps.launch", params: ["bundleID": .string("com.apple.Safari")]), controlValue: nil, row: nil)
        #expect(await eventually { await MainActor.run { s.phone.widgets.lastActionError?.contains("isn't in the list") == true } })
        s.phone.widgets.perform(ActionRef(op: "shortcuts.run", params: ["name": .string("Start focus")]), controlValue: nil, row: nil)
        #expect(await eventually { s.system.calls == ["shortcut Start focus"] })
        await s.phone.forgetMac()
        await s.mac.shutDown()
    }

    @Test func aDeviceAsksForAPermission() async throws {
        let s = try await setUp(grants: [])
        let session = try #require(s.phone.session)
        _ = try await session.request(.grantsRequest, GrantRequest(permission: .mediaControl), as: Empty.self)
        #expect(await eventually { await MainActor.run { s.mac.pendingGrantRequests.count == 1 } })
        await s.mac.answer(s.mac.pendingGrantRequests[0], allow: true)
        #expect(s.mac.devices.first?.record.grants.contains(.mediaControl) == true)
        #expect(await eventually(8) { await MainActor.run { s.phone.widgets.isAvailable("audio.setVolume") } }, "the new grant reaches the phone")
        await s.phone.forgetMac()
        await s.mac.shutDown()
    }

    @Test func threeCompanionsSeeTheSameState() async throws {
        let s = try await setUp(grants: [.mediaControl])
        let mac = try #require(s.phone.mac)
        var sessions: [CompanionSession] = []
        let seen = [Counter(), Counter(), Counter()]
        var listeners: [Task<Void, Never>] = []
        for index in 0..<3 {
            let session = Companion.session(mac)
            await session.start()
            #expect(await eventually { await session.state.isConnected })
            sessions.append(session)
            let counter = seen[index]
            listeners.append(Task {
                for await message in await session.subscribe(.stateSubscribe, StateSubscription(topics: ["audio"])) {
                    if message.body(as: StateSnapshot.self)?.values["audio.volume"] == .number(80) { counter.add() }
                }
            })
        }
        try await Task.sleep(for: .milliseconds(300))
        try s.system.setVolume(80)        // e.g. the volume keys on the Mac
        #expect(await eventually(5) { seen.allSatisfy { $0.count >= 1 } }, "every companion got the change")
        listeners.forEach { $0.cancel() }
        for session in sessions { await session.disconnect() }
        await s.phone.forgetMac()
        await s.mac.shutDown()
    }

    @Test func aCommandsOutcomeSurvivesAReconnect() async throws {
        let s = try await setUp(grants: [.mediaControl])
        let session = try #require(s.phone.session)
        let key = UUID()
        try await session.call(.audioSetMute, SetMute(muted: true), idem: key)
        await session.networkChanged()
        await session.disconnect()
        await session.start()
        #expect(await eventually { await session.state.isConnected })
        let outcome = try await session.request(.commandOutcome, CommandOutcomeQuery(idem: key), as: CommandOutcome.self)
        #expect(outcome.status == "succeeded")
        try await session.call(.audioSetMute, SetMute(muted: true), idem: key)       // a resend with the same key
        #expect(s.system.calls.filter { $0 == "mute true" }.count == 1, "never runs twice")
        await s.phone.forgetMac()
        await s.mac.shutDown()
    }
}
