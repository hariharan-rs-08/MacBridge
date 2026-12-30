import Foundation
import Testing
@testable import BridgeProtocol

/// Fixtures pin the wire shape of protocol v1 (docs 4.2, 9.7). Changing a
/// message without updating its fixture fails these tests.
enum Fixtures {
    static var directory: URL {
        Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent("v1")
    }

    static func data(_ name: String, invalid: Bool = false) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent((invalid ? "invalid/" : "") + name + ".json"))
    }

    static var validNames: [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }
}

/// Re-encodes a decoded message with its concrete body type.
private func reencode(_ message: IncomingMessage) throws -> Data {
    func make<B: BridgeBody>(_ body: B?) throws -> Data {
        let h = message.header
        return try BridgeJSON.encode(Envelope<B>(
            v: h.v, id: h.id, kind: h.kind, op: h.op, re: h.re, stream: h.stream, seq: h.seq, idem: h.idem,
            deadlineMs: h.deadlineMs, sentAt: h.sentAt, body: body, error: h.error
        ))
    }
    if let body = message.body {
        // Heartbeats without a body decode to an empty Heartbeat; keep them bodiless.
        if message.header.kind == .heartbeat, !message.header.hasBody { return try make(Optional<Heartbeat>.none) }
        return try make(body)
    }
    return try make(Optional<Empty>.none)
}

private func jsonObject(_ data: Data) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
}

@Suite("Fixtures: valid messages")
struct ValidFixtureTests {
    @Test(arguments: Fixtures.validNames)
    func decodes(_ name: String) throws {
        let data = try Fixtures.data(name)
        _ = try OperationRegistry.v1.decode(data)
    }

    @Test(arguments: Fixtures.validNames.filter { !$0.contains("extra-fields") })
    func roundTripsExactly(_ name: String) throws {
        let data = try Fixtures.data(name)
        let message = try OperationRegistry.v1.decode(data)
        let again = try reencode(message)
        #expect(try jsonObject(again) == jsonObject(data), "\(name) changed in a round trip:\n\(String(decoding: again, as: UTF8.self))")
    }

    @Test func everyOperationHasRequestAndResponseFixtures() {
        let names = Set(Fixtures.validNames)
        for op in OperationRegistry.v1.operations {
            #expect(names.contains("\(op).request"), "missing fixture \(op).request.json")
            #expect(names.contains("\(op).response"), "missing fixture \(op).response.json")
        }
    }

    @Test func bodiesHaveTheirTypes() throws {
        let hello = try OperationRegistry.v1.decode(Fixtures.data("session.hello.request"))
        #expect(hello.body(as: Hello.self)?.locale == "en-IN")
        let welcome = try #require(try OperationRegistry.v1.decode(Fixtures.data("session.hello.response")).body(as: Welcome.self))
        #expect(welcome.capabilities.count == 3)
        #expect(welcome.capabilities[2].requiresConfirmation)
        let result = try #require(try OperationRegistry.v1.decode(Fixtures.data("pair.result.response")).body(as: PairResult.self))
        #expect(result.usbLinkKey.count == 32)
    }

    @Test func extraFieldsAreIgnored() throws {
        let message = try OperationRegistry.v1.decode(Fixtures.data("extra-fields.request"))
        #expect(message.body(as: Empty.self) != nil)
    }

    @Test func errorResponseHasNoBody() throws {
        let message = try OperationRegistry.v1.decode(Fixtures.data("pair.result.error"))
        #expect(message.body == nil)
        #expect(message.header.error?.code == .pairRejected)
    }

    @Test func unknownGoodbyeReasonIsKept() throws {
        let goodbye = try #require(try OperationRegistry.v1.decode(Fixtures.data("goodbye.unknown-reason")).body(as: Goodbye.self))
        #expect(goodbye.reason == .unknown("updating"))
    }
}

@Suite("Fixtures: invalid messages")
struct InvalidFixtureTests {
    func error(_ name: String) throws -> ProtocolError? {
        let frame = try Fixtures.data(name, invalid: true)
        do {
            _ = try OperationRegistry.v1.decode(frame)
            return nil
        } catch {
            return error
        }
    }

    @Test func unknownOperationIsAnswerable() throws {
        let e = try #require(try error("unknown-operation"))
        #expect(e.code == .unknownOperation)
        #expect(e.answerable)
    }

    @Test func missingRequiredFieldIsAnswerableInvalidBody() throws {
        let e = try #require(try error("missing-required-field"))
        #expect(e.code == .invalidBody)
        #expect(e.answerable)
        if case let .invalidBody(_, _, detail) = e { #expect(detail.contains("locale")) }
    }

    @Test(arguments: ["response-with-body-and-error", "unknown-kind", "request-without-op",
                      "unsupported-envelope-version", "event-for-non-subscription", "not-json"])
    func violationsCloseTheSession(_ name: String) throws {
        let e = try #require(try error(name), "\(name) was accepted")
        #expect(e.code == .protocolViolation)
        #expect(!e.answerable)
    }
}

/// Writes request/response fixtures for operations that have none yet
/// (MACBRIDGE_WRITE_FIXTURES=1). Existing fixtures are never overwritten.
@Suite("Fixture writer")
struct FixtureWriter {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MACBRIDGE_WRITE_FIXTURES"] == "1"))
    func writeMissing() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/v1")
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        var counter = 0
        func id() -> UUID {
            counter += 1
            return UUID(uuidString: String(format: "0F%06X-0000-4000-8000-000000000000", counter))!
        }
        func write<Q: BridgeBody, R: BridgeBody>(_ op: OperationID, _ request: Q, _ response: R, event: R? = nil) throws {
            let requestURL = folder.appendingPathComponent("\(op).request.json")
            guard !FileManager.default.fileExists(atPath: requestURL.path) else { return }
            var envelope = Envelope.request(op, request)
            envelope.id = id()
            envelope.sentAt = time
            try BridgeJSON.encode(envelope).write(to: requestURL)
            let header = try BridgeJSON.decoder().decode(EnvelopeHeader.self, from: BridgeJSON.encode(envelope))
            var answer = Envelope.response(to: header, response)
            answer.id = id()
            answer.sentAt = time
            try BridgeJSON.encode(answer).write(to: folder.appendingPathComponent("\(op).response.json"))
            if let event {
                var message = Envelope.event(op, stream: envelope.id, seq: 1, event)
                message.id = id()
                message.sentAt = time
                try BridgeJSON.encode(message).write(to: folder.appendingPathComponent("\(op).event.json"))
            }
        }
        let state = StateSnapshot(values: [
            "audio.volume": .number(56), "audio.muted": .bool(false), "audio.output": .text("BuiltInSpeakerDevice"),
            "audio.outputs": .rows([["id": .string("BuiltInSpeakerDevice"), "label": .string("MacBook Speakers")]]),
        ])
        try write(.stateSubscribe, StateSubscription(topics: ["audio"]), state, event: state)
        try write(.appsLaunch, LaunchApp(bundleID: "com.apple.Safari"), Empty())
        try write(.processesQuit, QuitApp(bundleID: "com.apple.Safari", force: false, confirmed: true), Empty())
        try write(.audioSetVolume, SetVolume(value: 42), Empty())
        try write(.audioSetMute, SetMute(muted: true), Empty())
        try write(.audioSetOutput, SetOutput(id: "BuiltInSpeakerDevice"), Empty())
        try write(.mediaKey, MediaKeyPress(key: "playPause"), Empty())
        try write(.mediaAppCommand, MediaAppCommand(app: "com.apple.Music", command: "next"), Empty())
        try write(.shortcutsRun, RunShortcut(name: "Start focus"), Empty())
        try write(.grantsRequest, GrantRequest(permission: .mediaControl), Empty())
        try write(.commandOutcome, CommandOutcomeQuery(idem: UUID(uuidString: "0E000000-0000-4000-8000-000000000001")!),
                  CommandOutcome(status: "succeeded"))
        let fixed = UUID(uuidString: "0D000000-0000-4000-8000-000000000001")!
        let dashboard = Dashboard(id: fixed, revision: 3, name: "Overview", pages: [
            DashboardPage(id: UUID(uuidString: "0D000000-0000-4000-8000-000000000002")!, name: "Activity", widgets: [
                DashboardWidget(id: UUID(uuidString: "0D000000-0000-4000-8000-000000000003")!, kind: "cpu.overview", size: .large),
            ]),
        ])
        try write(.dashboardsList, Empty(), DashboardList(dashboards: [dashboard]), event: DashboardList(dashboards: [dashboard]))
        try write(.dashboardsSave, dashboard, DashboardSaved(revision: 4))
        try write(.dashboardsDelete, DashboardDelete(id: fixed, revision: 4), Empty())
        try write(.simulatorBoot, SimulatorAction(udid: "0D200000-0000-4000-8000-000000000001"), Empty())
        try write(.simulatorShutdown, SimulatorAction(udid: "0D200000-0000-4000-8000-000000000001"), Empty())
        let automationID = UUID(uuidString: "0D300000-0000-4000-8000-000000000001")!
        let automation = Automation(id: automationID, revision: 2, name: "Evening", owner: Automation.localOwner,
                                    trigger: .schedule(time: "19:00", weekdays: [2, 3, 4, 5, 6]),
                                    conditions: [.timeBetween(from: "07:00", to: "22:00")],
                                    steps: [AutomationStep(op: .audioSetVolume, params: ["value": .number(20)])])
        let run = AutomationRun(id: UUID(uuidString: "0D300000-0000-4000-8000-000000000002")!, automationID: automationID, name: "Evening",
                                trigger: "device", started: time, finished: time, outcome: "succeeded")
        let alert = AlertRecord(id: UUID(uuidString: "0D300000-0000-4000-8000-000000000003")!, time: time, kind: "alert", title: "Build done")
        try write(.automationsList, Empty(), AutomationList(automations: [automation]), event: AutomationList(automations: [automation]))
        try write(.automationsSave, automation, AutomationSaved(revision: 3))
        try write(.automationsDelete, AutomationRef(id: automationID, revision: 3), Empty())
        try write(.automationsSetEnabled, AutomationRef(id: automationID, enabled: false), Empty())
        try write(.automationsRun, AutomationRef(id: automationID), run)
        try write(.automationsHistory, Empty(), AutomationHistory(runs: [run]), event: AutomationHistory(runs: [run]))
        try write(.notificationsHistory, Empty(), NotificationHistory(alerts: [alert]), event: NotificationHistory(alerts: [alert]))
        try write(.notificationsPreferences, NotificationPreferences(), NotificationPreferences())
        try write(.notificationsPost, PostAlert(title: "Build done"), Empty())
        try write(.stateSnapshot, StateSubscription(topics: ["audio"]), state)
        try write(.audioSetDeviceVolume, SetDeviceVolume(id: "BuiltInSpeakerDevice", value: 42), Empty())
        let picture = Data([0xFF, 0xD8, 0xFF, 0xD9])
        try write(.mediaArtwork, ArtworkRequest(id: "a1b2c3"), Artwork(id: "a1b2c3", jpeg: picture))
        try write(.appsIcon, ArtworkRequest(id: "com.apple.Safari"), Artwork(id: "com.apple.Safari", jpeg: picture))
        try write(.automationTemplates, Empty(), AutomationTemplateList(templates: [
            AutomationTemplate(id: "quietEvening", name: "Quiet evening", summary: "Every day at 21:00", symbol: "moon", isAutomatic: true),
        ]))
        let server = ServerRef(id: "4242:1800000000", confirmed: true)
        try write(.serversStop, server, Empty())
        try write(.serversRestart, server, Empty())
        try write(.bluetoothConnect, BluetoothDeviceRef(address: "aa-bb-cc-dd-ee-ff"), Empty())
        try write(.bluetoothDisconnect, BluetoothDeviceRef(address: "aa-bb-cc-dd-ee-ff"), Empty())
        try write(.bluetoothDisconnectInput, BluetoothDeviceRef(address: "aa-bb-cc-dd-ee-ff", confirmed: true), Empty())
        try write(.systemLock, Empty(), Empty())
        try write(.systemWake, Empty(), Empty())
        try write(.systemKeepAwake, KeepAwakeRequest(on: true, duration: "60"), Empty())
        try write(.automationCreateFromTemplate, CreateFromTemplate(templateID: "quietEvening"), AutomationCreated(id: automationID, revision: 1))
    }
}
