import AgentRuntime
import BridgeProtocol
import BridgeTestSupport
import Foundation
import Testing
@testable import AgentCapabilities

private func message<B: BridgeBody>(_ op: OperationID, _ body: B) throws -> IncomingMessage {
    try OperationRegistry.v1.decode(BridgeJSON.encode(Envelope.request(op, body)))
}

private func context(_ grants: Set<PermissionID>) -> RequestContext {
    RequestContext(principal: .device(UUID()), deviceID: UUID(), grants: grants, requestID: UUID(), instanceID: UUID(), deadline: nil)
}

private let all: Set<PermissionID> = [.mediaControl, .applicationsLaunch, .processesSignal, .shortcutsExecute]

func handler(_ controls: FakeSystemControls = FakeSystemControls(),
             settings: ControlSettings = ControlSettings(launchableApps: ["com.apple.Notes", "com.apple.Safari"], shortcuts: ["Start focus"])) -> ControlsHandler {
    ControlsHandler(controls: controls, settings: { settings }, selfBundleID: "com.macbridge", clock: ManualClock(now: 0))
}

private func code(_ body: () async throws -> Void) async -> ErrorCode? {
    do { try await body(); return nil } catch let error as WireError { return error.code } catch { return nil }
}

@Suite("ControlsHandler (FR-06, FR-07)")
struct ControlsHandlerTests {
    @Test func moduleIsLinked() { #expect(AgentCapabilitiesModule.name == "AgentCapabilities") }

    @Test func volumeMuteOutput() async throws {
        let controls = FakeSystemControls()
        let h = handler(controls)
        _ = try await h.handle(try message(.audioSetVolume, SetVolume(value: 42)), context: context(all))
        _ = try await h.handle(try message(.audioSetMute, SetMute(muted: true)), context: context(all))
        _ = try await h.handle(try message(.audioSetOutput, SetOutput(id: "buds")), context: context(all))
        #expect(controls.calls == ["volume 42", "mute true", "output buds"])
        #expect(await code { _ = try await h.handle(try message(.audioSetVolume, SetVolume(value: 140)), context: context(all)) } == .invalidInput)
        #expect(await code { _ = try await h.handle(try message(.audioSetOutput, SetOutput(id: "nope")), context: context(all)) } == .invalidInput)
    }

    @Test func outputsWithoutSoftwareVolumeAreUnsupported() async throws {
        let controls = FakeSystemControls(audio: AudioState(volume: nil, muted: nil, outputID: "hdmi", outputs: [AudioOutput(id: "hdmi", name: "TV")]))
        let h = handler(controls)
        #expect(await h.availability(of: .audioSetVolume) == .unsupported)
        #expect(await code { _ = try await h.handle(try message(.audioSetVolume, SetVolume(value: 10)), context: context(all)) } == .unsupported)
    }

    @Test func mediaKeysNeedAccessibility() async throws {
        let controls = FakeSystemControls(accessibilityTrusted: false)
        let h = handler(controls)
        #expect(await h.availability(of: .mediaKey) == .osPermissionRequired)
        #expect(await code { _ = try await h.handle(try message(.mediaKey, MediaKeyPress(key: "next")), context: context(all)) } == .osPermissionRequired)
    }

    @Test func launchOnlyListedApps() async throws {
        let controls = FakeSystemControls()
        let h = handler(controls)
        _ = try await h.handle(try message(.appsLaunch, LaunchApp(bundleID: "com.apple.Notes")), context: context(all))
        #expect(controls.calls == ["launch com.apple.Notes"])
        #expect(await code { _ = try await h.handle(try message(.appsLaunch, LaunchApp(bundleID: "com.apple.Music")), context: context(all)) } == .invalidInput)
        #expect(await code { _ = try await h.handle(try message(.appsLaunch, LaunchApp(bundleID: "; rm -rf /")), context: context(all)) } == .invalidInput)
    }

    @Test func quitRules() async throws {
        let controls = FakeSystemControls(running: [RunningApp(bundleID: "com.apple.Safari", name: "Safari"),
                                                    RunningApp(bundleID: "com.apple.finder", name: "Finder"),
                                                    RunningApp(bundleID: "com.macbridge", name: "MacBridge")])
        let h = handler(controls)
        #expect(await code { _ = try await h.handle(try message(.processesQuit, QuitApp(bundleID: "com.apple.finder", confirmed: true)), context: context(all)) } == .unsupported)
        #expect(await code { _ = try await h.handle(try message(.processesQuit, QuitApp(bundleID: "com.macbridge", confirmed: true)), context: context(all)) } == .unsupported)
        #expect(await code { _ = try await h.handle(try message(.processesQuit, QuitApp(bundleID: "com.apple.Notes", confirmed: true)), context: context(all)) } == .invalidInput)
        _ = try await h.handle(try message(.processesQuit, QuitApp(bundleID: "com.apple.Safari", force: true, confirmed: true)), context: context(all))
        #expect(controls.calls == ["quit com.apple.Safari force=true"])
    }

    @Test func shortcutsOnlyListedOnes() async throws {
        let controls = FakeSystemControls(shortcuts: ["Start focus", "Delete everything"])
        let h = handler(controls)
        _ = try await h.handle(try message(.shortcutsRun, RunShortcut(name: "Start focus")), context: context(all))
        #expect(await code { _ = try await h.handle(try message(.shortcutsRun, RunShortcut(name: "Delete everything")), context: context(all)) } == .invalidInput)
        #expect(controls.calls == ["shortcut Start focus"])
    }

    @Test func mediaApps() async throws {
        let controls = FakeSystemControls()
        let h = handler(controls)
        _ = try await h.handle(try message(.mediaAppCommand, MediaAppCommand(app: "com.apple.Music", command: "next")), context: context(all))
        #expect(await code { _ = try await h.handle(try message(.mediaAppCommand, MediaAppCommand(app: "com.spotify.client", command: "next")), context: context(all)) } == .unsupported)
        #expect(await code { _ = try await h.handle(try message(.mediaAppCommand, MediaAppCommand(app: "com.evil.app", command: "next")), context: context(all)) } == .invalidInput)
        #expect(controls.calls == ["app com.apple.Music next"])
    }

    @Test func stateFollowsGrants() async throws {
        let hub = StateHub(clock: ManualClock(now: 0))
        await hub.add(handler())
        let audioOnly = try await hub.subscribe(try message(.stateSubscribe, StateSubscription(topics: ["audio", "apps", "shortcuts", "media"])),
                                              context: context([.mediaControl]))
        let snapshot = try #require(audioOnly.first as? StateSnapshot)
        #expect(snapshot.values["audio.volume"] == .number(50))
        #expect(snapshot.values["media.apps"] == .rows([
            ["id": .string("com.apple.Music"), "label": .string("Music"), "running": .bool(false), "status": .string("Closed")],
        ]))
        #expect(snapshot.values["apps.launchable"] == nil, "no apps grant")
        #expect(snapshot.values["shortcuts.list"] == nil, "no shortcuts grant")

        let full = try await hub.subscribe(try message(.stateSubscribe, StateSubscription(topics: ["apps", "shortcuts"])), context: context(all))
        let values = try #require(full.first as? StateSnapshot).values
        #expect(values["apps.launchable"] == .rows([
            ["id": .string("com.apple.Notes"), "label": .string("Notes"), "running": .bool(false),
             "notRunning": .bool(true), "status": .string("Not running")],
            ["id": .string("com.apple.Safari"), "label": .string("Safari"), "running": .bool(true),
             "notRunning": .bool(false), "status": .string("Running")],
        ]))
        #expect(values["shortcuts.list"] == .rows([["id": .string("Start focus"), "label": .string("Start focus")]]))
    }

    @Test func stateUpdatesAfterACommand() async throws {
        let h = handler()
        let hub = StateHub(clock: ManualClock(now: 0))
        await hub.add(h)
        let stream = try await hub.subscribe(try message(.stateSubscribe, StateSubscription(topics: ["audio"])), context: context(all))
        _ = try await h.handle(try message(.audioSetVolume, SetVolume(value: 77)), context: context(all))
        var iterator = stream.events.makeAsyncIterator()
        let next = try #require(await iterator.next() as? StateSnapshot)
        #expect(next.values["audio.volume"] == .number(77))
    }

    @Test func bundleIDs() {
        #expect(ControlSettings.isBundleID("com.apple.Safari"))
        #expect(!ControlSettings.isBundleID("Safari"))
        #expect(!ControlSettings.isBundleID("com..apple"))
        #expect(!ControlSettings.isBundleID("com.apple.Safari; ls"))
    }
}

/// Read-only checks of the real adapters on this Mac (nothing is changed).
@Suite("MacSystemControls (read-only)")
struct MacSystemControlsTests {
    @Test func readsAudioAndApps() {
        let controls = MacSystemControls()
        let audio = controls.audioState()
        if let volume = audio.volume { #expect((0...100).contains(volume)) }
        if let output = audio.outputID { #expect(audio.outputs.contains { $0.id == output }) }
        #expect(controls.runningApps().allSatisfy { !$0.bundleID.isEmpty })
        #expect(controls.isInstalled(bundleID: "com.apple.finder"))
        #expect(!controls.isInstalled(bundleID: "com.example.not-installed"))
    }
}

@Suite("Control widgets")
struct ControlWidgetTests {
    @Test func allValidateAndUseOnlyOfferedOperations() throws {
        let message = try UICatalog.encoding(WidgetCatalog(catalogVersion: 1, widgets: ControlWidgets.all))
        let ops = Set(ControlsHandler(controls: FakeSystemControls(), settings: { ControlSettings() }).policies.map(\.op.rawValue))
        let report = CatalogLoader.load(Data(try #require(message.definition).utf8), rendererLevel: 1, availableOperations: ops)
        for widget in report.widgets {
            // Ready, or the fallback of a widget made for a newer renderer.
            guard widget.node(for: .medium) != nil else { Issue.record("\(widget.id): \(widget.status)"); continue }
            #expect(widget.warnings.isEmpty, "\(widget.id): \(widget.warnings)")
        }
        #expect(report.widgets.count == ControlWidgets.all.count)
    }
}
