import AgentRuntime
import BridgeCore
import BridgeProtocol
import BridgeTestSupport
import Foundation
import Testing
@testable import AgentServer

struct Ping: BridgeBody { var n: Int }
struct Pong: BridgeBody { var n: Int }
struct Risky: ConfirmableBody { var confirmed: Bool? }

extension OperationID {
    static let testRead: OperationID = "test.read"
    static let testCommand: OperationID = "test.command"
    static let testSlow: OperationID = "test.slow"
    static let testRisky: OperationID = "test.risky"
    static let testLocked: OperationID = "test.locked"
    static let testMissingOS: OperationID = "test.os"
}

let testRegistry = OperationRegistry([
    OperationSpec(.testRead, request: Ping.self, response: Pong.self, idempotent: true),
    OperationSpec(.testCommand, request: Ping.self, response: Pong.self, idempotent: false),
    OperationSpec(.testSlow, request: Ping.self, response: Pong.self, idempotent: false),
    OperationSpec(.testRisky, request: Risky.self, response: Empty.self, idempotent: false),
    OperationSpec(.testLocked, request: Ping.self, response: Pong.self, idempotent: false),
    OperationSpec(.testMissingOS, request: Ping.self, response: Pong.self, idempotent: false),
])

/// Counts runs; echoes `n`; `test.slow` sleeps on the manual clock.
actor TestHandler: OperationHandler {
    nonisolated let policies: [OperationPolicy] = [
        OperationPolicy(.testRead, kind: .read, permission: nil),
        OperationPolicy(.testCommand, kind: .command, permission: "test.write", rateLimit: RateLimit(3, per: 60)),
        OperationPolicy(.testSlow, kind: .command, permission: nil),
        OperationPolicy(.testRisky, kind: .command, permission: nil, requiresConfirmation: true),
        OperationPolicy(.testLocked, kind: .command, permission: nil, allowedWhileLocked: false),
        OperationPolicy(.testMissingOS, kind: .command, permission: nil),
    ]
    private(set) var runs = 0
    let clock: ManualClock
    init(clock: ManualClock) { self.clock = clock }

    nonisolated func availability(of op: OperationID) async -> Availability {
        op == .testMissingOS ? .osPermissionRequired : .available
    }

    func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        runs += 1
        if request.header.op == .testSlow { try? await clock.sleep(for: 30) }
        if request.header.op == .testRisky { return Empty() }
        guard let ping = request.body(as: Ping.self) else { throw WireError(code: .invalidInput, message: "no ping") }
        if ping.n < 0 { throw WireError(code: .failed, message: "negative") }
        return Pong(n: ping.n)
    }
}

struct RouterFixture {
    let clock = ManualClock(now: 100)
    let audit = InMemoryAuditSink()
    let environment = StaticSessionEnvironment()
    let router: OperationRouter
    let handler: TestHandler
    let device = UUID()

    init() async {
        router = OperationRouter(registry: testRegistry, clock: clock, audit: audit, environment: environment)
        handler = TestHandler(clock: clock)
        await router.register(handler)
    }

    func request<B: BridgeBody>(_ op: OperationID, _ body: B, idem: UUID? = nil, deadlineMs: Int? = nil) throws -> IncomingMessage {
        try testRegistry.decode(BridgeJSON.encode(Envelope.request(op, body, idem: idem, deadlineMs: deadlineMs)))
    }

    func route(_ message: IncomingMessage, grants: Set<PermissionID> = ["test.write"]) async -> OperationRouter.Outcome {
        await router.route(message, deviceID: device, grants: grants, instanceID: UUID())
    }
}

private func code(_ outcome: OperationRouter.Outcome) -> ErrorCode? {
    if case let .error(error) = outcome { return error.code }
    return nil
}

private func pong(_ outcome: OperationRouter.Outcome) -> Int? {
    if case let .body(body) = outcome { return (body as? Pong)?.n }
    return nil
}

@Suite("OperationRouter (docs 4.7)")
struct OperationRouterTests {
    @Test func runsTheHandler() async throws {
        let f = await RouterFixture()
        #expect(pong(await f.route(try f.request(.testRead, Ping(n: 7)))) == 7)
    }

    @Test func permissionIsChecked() async throws {
        let f = await RouterFixture()
        #expect(code(await f.route(try f.request(.testCommand, Ping(n: 1)), grants: [])) == .permissionNotGranted)
        #expect(await f.handler.runs == 0)
    }

    @Test func lockedScreenPolicy() async throws {
        let f = await RouterFixture()
        f.environment.send(.screenLocked)
        #expect(code(await f.route(try f.request(.testLocked, Ping(n: 1)))) == .macLocked)
        #expect(pong(await f.route(try f.request(.testRead, Ping(n: 1)))) == 1, "allowed while locked")
        await f.router.setAllowedWhileLocked(true, for: .testLocked)
        #expect(pong(await f.route(try f.request(.testLocked, Ping(n: 2)))) == 2, "the Mac setting overrides")
    }

    @Test func missingMacPermission() async throws {
        let f = await RouterFixture()
        #expect(code(await f.route(try f.request(.testMissingOS, Ping(n: 1)))) == .osPermissionRequired)
    }

    @Test func confirmationIsRequired() async throws {
        let f = await RouterFixture()
        #expect(code(await f.route(try f.request(.testRisky, Risky(confirmed: nil)))) == .confirmationRequired)
        #expect(code(await f.route(try f.request(.testRisky, Risky(confirmed: false)))) == .confirmationRequired)
        if case .body = await f.route(try f.request(.testRisky, Risky(confirmed: true))) {} else { Issue.record("confirmed should run") }
    }

    @Test func aRepeatedIdempotencyKeyNeverRunsTwice() async throws {
        let f = await RouterFixture()
        let key = UUID()
        #expect(pong(await f.route(try f.request(.testCommand, Ping(n: 5), idem: key))) == 5)
        #expect(pong(await f.route(try f.request(.testCommand, Ping(n: 9), idem: key))) == 5, "stored result")
        #expect(await f.handler.runs == 1)
        f.clock.advance(by: 601)
        #expect(pong(await f.route(try f.request(.testCommand, Ping(n: 9), idem: key))) == 9, "expired after 10 minutes")
    }

    @Test func storedFailuresAreReplayedToo() async throws {
        let f = await RouterFixture()
        let key = UUID()
        #expect(code(await f.route(try f.request(.testCommand, Ping(n: -1), idem: key))) == .failed)
        #expect(code(await f.route(try f.request(.testCommand, Ping(n: 1), idem: key))) == .failed)
        #expect(await f.handler.runs == 1)
    }

    @Test func perOperationRateLimit() async throws {
        let f = await RouterFixture()
        for n in 0..<3 { #expect(pong(await f.route(try f.request(.testCommand, Ping(n: n)))) == n) }
        let limited = await f.route(try f.request(.testCommand, Ping(n: 3)))
        #expect(code(limited) == .rateLimited)
        f.clock.advance(by: 61)
        #expect(pong(await f.route(try f.request(.testCommand, Ping(n: 4)))) == 4)
    }

    @Test func readRateLimitIsSixtyPerTenSeconds() async throws {
        let f = await RouterFixture()
        for _ in 0..<60 { _ = await f.route(try f.request(.testRead, Ping(n: 1))) }
        #expect(code(await f.route(try f.request(.testRead, Ping(n: 1)))) == .rateLimited)
    }

    @Test func deadlineGivesOutcomeUnknownForCommands() async throws {
        let f = await RouterFixture()
        let task = Task { await f.route(try f.request(.testSlow, Ping(n: 1), deadlineMs: 2000)) }
        for _ in 0..<1000 where f.clock.sleeperCount < 2 { await Task.yield() }
        f.clock.advance(by: 2.5)
        #expect(code(try await task.value) == .outcomeUnknown)
    }

    @Test func commandsAreAuditedReadsAreNot() async throws {
        let f = await RouterFixture()
        _ = await f.route(try f.request(.testRead, Ping(n: 1)))
        _ = await f.route(try f.request(.testCommand, Ping(n: 1)))
        _ = await f.route(try f.request(.testCommand, Ping(n: 1)), grants: [])
        let entries = await f.audit.entries
        #expect(entries.map(\.outcome) == ["ok", "auth.permission_not_granted"])
        #expect(entries.allSatisfy { $0.op == .testCommand && $0.principal == "device:\(f.device.uuidString)" })
    }

    @Test func capabilitiesReflectGrantsAndAvailability() async {
        let f = await RouterFixture()
        let list = await f.router.capabilities(grants: [])
        let byID = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        #expect(byID[.testCommand]?.availability == .permissionRequired)
        #expect(byID[.testRead]?.availability == .available)
        #expect(byID[.testMissingOS]?.availability == .osPermissionRequired)
        #expect(byID[.testRisky]?.requiresConfirmation == true)
        #expect(byID[.testLocked]?.allowedWhileLocked == false)
    }
}

@Suite("Grant requests and outcomes")
struct GrantRequestTests {
    @Test func requestsAreLimitedAndExpire() async throws {
        let clock = ManualClock(now: 0)
        let seen = ApprovalLog2()
        let requests = GrantRequests(clock: clock) { seen.add($0) }
        let device = UUID()
        let context = RequestContext(principal: .device(device), deviceID: device, grants: ["system.metrics.read"], requestID: UUID(), instanceID: UUID(), deadline: nil)
        func ask(_ permission: PermissionID) async throws {
            _ = try await requests.handle(try OperationRegistry.v1.decode(BridgeJSON.encode(Envelope.request(.grantsRequest, GrantRequest(permission: permission)))), context: context)
        }
        try await ask(.mediaControl)
        try await ask(.mediaControl)                      // the same request again: no second prompt
        try await ask(.applicationsLaunch)
        try await ask(.shortcutsExecute)
        await #expect(throws: WireError.self) { try await ask(.processesSignal) }   // a 4th pending one
        try await ask("system.metrics.read")              // already granted: nothing to ask
        #expect(seen.count == 3)
        await #expect(throws: WireError.self) { try await ask("root.everything") }
        clock.advance(by: 601)
        #expect(await requests.waiting.isEmpty, "expired after 10 minutes")
    }

    @Test func outcomeOfACommand() async throws {
        let f = await RouterFixture()
        let key = UUID()
        _ = await f.route(try f.request(.testCommand, Ping(n: 3), idem: key))
        #expect(await f.router.outcome(deviceID: f.device, idem: key).status == "succeeded")
        #expect(await f.router.outcome(deviceID: f.device, idem: UUID()).status == "unknown")
        let failed = UUID()
        _ = await f.route(try f.request(.testCommand, Ping(n: -1), idem: failed))
        #expect(await f.router.outcome(deviceID: f.device, idem: failed).status == "failed")
    }

    @Test func lockedSwitchPerPermission() async throws {
        let f = await RouterFixture()
        #expect(await f.router.allowedWhileLocked(permission: "test.write") == true)
        await f.router.setAllowedWhileLocked(false, forPermission: "test.write")
        #expect(await f.router.allowedWhileLocked(permission: "test.write") == false)
        f.environment.send(.screenLocked)
        let outcome = await f.route(try f.request(.testCommand, Ping(n: 1)))
        if case let .error(error) = outcome { #expect(error.code == .macLocked) } else { Issue.record("should be locked") }
    }
}

final class ApprovalLog2: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [GrantRequestEvent] = []
    func add(_ item: GrantRequestEvent) { lock.withLock { items.append(item) } }
    var count: Int { lock.withLock { items.count } }
}
