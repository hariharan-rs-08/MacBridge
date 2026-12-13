import AgentRuntime
import BridgeProtocol
import BridgeTestSupport
import Foundation
import Testing
@testable import AgentAutomation

/// Records the steps it is asked to run; knows a few operations.
final class FakeInvoker: OperationInvoker, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    let permissions: [OperationID: PermissionID?] = [
        .audioSetVolume: .mediaControl, .appsLaunch: .applicationsLaunch, .mediaKey: .mediaControl, .capabilitiesList: .none,
    ]
    var calls: [String] { lock.withLock { log } }

    func permission(for op: OperationID) async -> PermissionID?? { permissions[op].map { .some($0) } ?? nil }

    func invoke(_ op: OperationID, params: [String: ParamValue], principal: Principal, grants: Set<PermissionID>) async -> WireError? {
        let who: String = switch principal {
        case .device: "device"
        case .automation: "automation"
        case .localUser: "local"
        }
        lock.withLock { log.append("\(op.rawValue) as \(who)") }
        return nil
    }
}

final class Grants: @unchecked Sendable {
    private let lock = NSLock()
    private var table: [String: Set<PermissionID>]
    init(_ table: [String: Set<PermissionID>]) { self.table = table }
    func get(_ owner: String) -> Set<PermissionID>? { lock.withLock { table[owner] } }
    func set(_ owner: String, _ grants: Set<PermissionID>?) { lock.withLock { table[owner] = grants } }
}

let phone = UUID()
let volume = AutomationStep(op: .audioSetVolume, params: ["value": .number(20)])

func engine(_ grants: Grants, invoker: FakeInvoker = FakeInvoker()) async -> AutomationEngine {
    let engine = AutomationEngine(storage: InMemoryAutomationStorage(), hooks: AutomationEngine.Hooks(grants: { grants.get($0) }), clock: ManualClock(now: 0))
    await engine.attach(invoker)
    return engine
}

@Suite("AutomationEngine (FR-10, docs 6.8)", .serialized)
struct AutomationEngineTests {
    @Test func unattendedStepsNeedTheUnattendedGrant() async throws {
        let grants = Grants([phone.uuidString: [.mediaControl, .automationManage]])
        let invoker = FakeInvoker()
        let e = await engine(grants, invoker: invoker)
        let automation = Automation(name: "Night", owner: phone.uuidString, trigger: .event("macWoke"), steps: [volume])
        try await e.save(automation, by: phone.uuidString)
        let refused = await e.execute(await e.all[0], trigger: "macWoke")
        #expect(refused.outcome == "refused" && invoker.calls.isEmpty)

        grants.set(phone.uuidString, [.mediaControl, .unattended(.mediaControl)])
        let ran = await e.execute(await e.all[0], trigger: "macWoke")
        #expect(ran.outcome == "succeeded")
        #expect(invoker.calls == ["audio.setVolume as automation"])
    }

    @Test func theOwnersCurrentGrantIsCheckedAtRunTime() async throws {
        let grants = Grants([phone.uuidString: [.mediaControl, .unattended(.mediaControl)]])
        let e = await engine(grants)
        try await e.save(Automation(name: "A", owner: "", trigger: .interval(minutes: 5), steps: [volume]), by: phone.uuidString)
        grants.set(phone.uuidString, [.unattended(.mediaControl)])     // the Mac user took media control away
        #expect(await e.execute(await e.all[0], trigger: "interval").outcome == "refused")
    }

    @Test func aManualRunUsesThePresentDevicesGrants() async throws {
        let grants = Grants([Automation.localOwner: [.mediaControl]])
        let invoker = FakeInvoker()
        let e = await engine(grants, invoker: invoker)
        try await e.save(Automation(name: "Macro", owner: "", trigger: .manual, steps: [volume]), by: Automation.localOwner)
        let device = UUID()
        let without = await e.execute(await e.all[0], trigger: "device", runAs: .device(device), grants: [])
        #expect(without.outcome == "refused")
        let with = await e.execute(await e.all[0], trigger: "device", runAs: .device(device), grants: [.mediaControl])
        #expect(with.outcome == "succeeded" && invoker.calls == ["audio.setVolume as device"])
    }

    @Test func revokingADeviceDisablesItsAutomations() async throws {
        let grants = Grants([phone.uuidString: [.mediaControl, .unattended(.mediaControl)]])
        let e = await engine(grants)
        try await e.save(Automation(name: "Mine", owner: "", trigger: .event("macWoke"), steps: [volume]), by: phone.uuidString)
        try await e.save(Automation(name: "Mac's", owner: "", trigger: .event("macWoke"), steps: [volume]), by: Automation.localOwner)
        await e.ownerRemoved(phone)
        let mine = try #require(await e.all.first { $0.name == "Mine" })
        #expect(!mine.enabled && mine.disabledReason != nil)
        #expect(await e.all.first { $0.name == "Mac's" }?.enabled == true)
    }

    @Test func aGoneOwnerIsRefusedAndDisabled() async throws {
        let grants = Grants([phone.uuidString: [.mediaControl, .unattended(.mediaControl)]])
        let e = await engine(grants)
        try await e.save(Automation(name: "A", owner: "", trigger: .event("macWoke"), steps: [volume]), by: phone.uuidString)
        grants.set(phone.uuidString, nil)
        #expect(await e.execute(await e.all[0], trigger: "macWoke").outcome == "refused")
        #expect(await e.all[0].enabled == false)
    }

    @Test(arguments: [
        Automation(name: "", owner: "", trigger: .manual, steps: [volume]),
        Automation(name: "No steps", owner: "", trigger: .manual, steps: []),
        Automation(name: "Too many", owner: "", trigger: .manual, steps: Array(repeating: volume, count: 21)),
        Automation(name: "Loop", owner: "", trigger: .manual, steps: [AutomationStep(op: .automationsRun)]),
        Automation(name: "Unknown op", owner: "", trigger: .manual, steps: [AutomationStep(op: "shell.exec")]),
        Automation(name: "Free read", owner: "", trigger: .manual, steps: [AutomationStep(op: .capabilitiesList)]),
        Automation(name: "Bad time", owner: "", trigger: .schedule(time: "25:00", weekdays: []), steps: [volume]),
        Automation(name: "Too often", owner: "", trigger: .interval(minutes: 1), steps: [volume]),
        Automation(name: "Device webhook", owner: "", trigger: .webhook(hookID: UUID()), steps: [volume]),
    ])
    func invalidAutomationsAreRefused(_ automation: Automation) async {
        let e = await engine(Grants([:]))
        await #expect(throws: WireError.self) { try await e.save(automation, by: phone.uuidString) }
    }

    @Test func onlyTheOwnerEdits() async throws {
        let e = await engine(Grants([:]))
        try await e.save(Automation(name: "Mine", owner: "", trigger: .manual, steps: [volume]), by: phone.uuidString)
        var stolen = await e.all[0]
        stolen.name = "Stolen"
        await #expect(throws: WireError.self) { try await e.save(stolen, by: UUID().uuidString) }
        await #expect(throws: WireError.self) { try await e.delete(stolen.id, by: UUID().uuidString) }
        try await e.save(stolen, by: Automation.localOwner)          // the Mac user may
        #expect(await e.all[0].owner == phone.uuidString, "owner never changes")
    }

    @Test func conditionsSkipTheRun() async throws {
        let e = AutomationEngine(storage: InMemoryAutomationStorage(),
                                 hooks: AutomationEngine.Hooks(grants: { _ in [.mediaControl] }, metric: { _ in 95 }), clock: ManualClock(now: 0))
        let invoker = FakeInvoker()
        await e.attach(invoker)
        try await e.save(Automation(name: "Quiet", owner: "", trigger: .manual, conditions: [.metricBelow(metric: "cpu.total", value: 50)],
                                    steps: [volume]), by: Automation.localOwner)
        #expect(await e.runFromMac(await e.all[0].id)?.outcome == "skipped")
        #expect(invoker.calls.isEmpty)
    }

    @Test func failuresRaiseAnAlert() async throws {
        let e = await engine(Grants([phone.uuidString: []]))
        try await e.save(Automation(name: "Broken", owner: "", trigger: .event("macWoke"), steps: [volume]), by: phone.uuidString)
        _ = await e.execute(await e.all[0], trigger: "macWoke")
        #expect(await e.alertHistory.first?.kind == "automationFailed")
    }

    @Test func alertStepsAreRecorded() async throws {
        let e = await engine(Grants([Automation.localOwner: []]))
        try await e.save(Automation(name: "Ping", owner: "", trigger: .manual,
                                    steps: [AutomationStep(op: .notificationsPost, params: ["title": .string("Build done")])]), by: Automation.localOwner)
        #expect(await e.runFromMac(await e.all[0].id)?.outcome == "succeeded")
        #expect(await e.alertHistory.first?.title == "Build done")
    }

    @Test func scheduleAndMetricTriggers() async throws {
        let e = await engine(Grants([Automation.localOwner: []]))
        try await e.save(Automation(name: "Morning", owner: "", trigger: .schedule(time: "07:30", weekdays: []),
                                    steps: [AutomationStep(op: .notificationsPost, params: ["title": .string("Hi")])]), by: Automation.localOwner)
        var morning = DateComponents()
        morning.year = 2027; morning.month = 1; morning.day = 4; morning.hour = 7; morning.minute = 30
        await e.tick(now: Calendar.current.date(from: morning)!)
        for _ in 0..<50 where await e.history.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(await e.history.first?.trigger == "schedule")
    }
}

@Suite("Webhooks (docs 6.9)")
struct WebhookTests {
    let hook = WebhookListener.Hook()
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func listener(_ fired: @escaping @Sendable (UUID) async -> Bool = { _ in true }) -> WebhookListener {
        let hook = self.hook
        return WebhookListener(hooks: { [hook] }, fire: fired)
    }

    func request(path: String? = nil, timestamp: Date? = nil, body: String = #"{"ok":true}"#, secret: Data? = nil, method: String = "POST") -> HTTPRequest {
        let stamp = String(Int((timestamp ?? now).timeIntervalSince1970))
        let signature = WebhookListener.signature(secret: secret ?? hook.secret, timestamp: stamp, body: Data(body.utf8))
        let text = "\(method) \(path ?? "/hooks/\(hook.id.uuidString)") HTTP/1.1\r\nX-MacBridge-Timestamp: \(stamp)\r\nX-MacBridge-Signature: \(signature)\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
        return HTTPRequest(Data(text.utf8))!
    }

    @Test func aSignedRequestIsAccepted() async {
        #expect(await listener().check(request(), now: now) == .accepted(hook.id))
    }

    @Test func refusals() async {
        let l = listener()
        #expect(await l.check(request(secret: Data(repeating: 1, count: 32)), now: now) == .refused(status: 401, reason: "Bad signature"))
        #expect(await l.check(request(timestamp: now.addingTimeInterval(-301)), now: now) == .refused(status: 401, reason: "Timestamp missing or outside 5 minutes"))
        #expect(await l.check(request(path: "/hooks/\(UUID().uuidString)"), now: now) == .refused(status: 404, reason: "Unknown hook"))
        #expect(await l.check(request(method: "GET"), now: now) == .refused(status: 405, reason: "POST only"))
    }

    @Test func replaysAreRefused() async {
        let l = listener()
        let once = request()
        #expect(await l.check(once, now: now) == .accepted(hook.id))
        #expect(await l.check(once, now: now) == .refused(status: 401, reason: "Replayed request"))
    }

    @Test func thirtyPerMinute() async {
        let l = listener()
        for index in 0..<30 { #expect(await l.check(request(body: "\(index)"), now: now) == .accepted(hook.id)) }
        #expect(await l.check(request(body: "31"), now: now) == .refused(status: 429, reason: "Too many requests"))
    }

    @Test func overLargeBodies() async {
        let big = String(repeating: "x", count: WebhookListener.maxBody + 1)
        #expect(await listener().check(request(body: big), now: now) == .refused(status: 413, reason: "Body over 64 KiB"))
    }

    @Test func overLoopbackForReal() async throws {
        let fired = Counter()
        let l = listener { _ in fired.add(); return true }
        let port = try await l.start(port: 0)
        defer { l.stop() }
        let stamp = String(Int(Date().timeIntervalSince1970))
        let body = Data("{}".utf8)
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/hooks/\(hook.id.uuidString)")!)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(stamp, forHTTPHeaderField: "X-MacBridge-Timestamp")
        request.setValue(WebhookListener.signature(secret: hook.secret, timestamp: stamp, body: body), forHTTPHeaderField: "X-MacBridge-Signature")
        let (_, response) = try await URLSession.shared.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 204)
        #expect(fired.count == 1)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func add() { lock.withLock { value += 1 } }
    var count: Int { lock.withLock { value } }
}
