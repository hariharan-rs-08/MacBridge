import BridgeProtocol
import Testing
@testable import AgentRuntime

@Test func moduleIsLinked() { #expect(AgentRuntimeModule.name == "AgentRuntime") }

@Test func staticEnvironmentFollowsEvents() async {
    let environment = StaticSessionEnvironment()
    environment.send(.screenLocked)
    #expect(await environment.isScreenLocked)
    environment.send(.userSwitchedOut)
    #expect(await environment.isActiveConsoleUser == false)
    environment.send(.screenUnlocked)
    #expect(await environment.isScreenLocked == false)
}

@Test func auditSinkKeepsEntries() async {
    let sink = InMemoryAuditSink()
    await sink.record(AuditEntry(time: .now, principal: "local", op: "apps.launch", outcome: "ok"))
    #expect(await sink.entries.count == 1)
}

import BridgeTestSupport
import Foundation

final class FixedProvider: StateProvider, @unchecked Sendable {
    let topics: [String: Set<PermissionID>]
    let delay: TimeInterval
    let changes: AsyncStream<Void>
    let continuation: AsyncStream<Void>.Continuation
    var value: Double = 1

    init(topic: String, permission: PermissionID, delay: TimeInterval = 0) {
        topics = [topic: [permission]]
        self.delay = delay
        (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    }

    func values(for topic: String) async -> [String: StateItem] {
        if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
        return ["\(topic).value": .number(value)]
    }
}

private func subscription(_ topics: [String]) throws -> IncomingMessage {
    try OperationRegistry.v1.decode(BridgeJSON.encode(Envelope.request(.stateSubscribe, StateSubscription(topics: topics))))
}

private func context(_ grants: Set<PermissionID>) -> RequestContext {
    RequestContext(principal: .device(UUID()), deviceID: UUID(), grants: grants, requestID: UUID(), instanceID: UUID(), deadline: nil)
}

@Test func hubFiltersTopicsByGrants() async throws {
    let hub = StateHub(clock: ManualClock(now: 0))
    await hub.add(FixedProvider(topic: "audio", permission: "media.control"))
    await hub.add(FixedProvider(topic: "developer", permission: "developer.status.read"))
    let stream = try await hub.subscribe(try subscription(["audio", "developer", "secret"]), context: context(["media.control"]))
    #expect((stream.first as? StateSnapshot)?.values == ["audio.value": .number(1)])
}

@Test func providerChangesReachSubscribers() async throws {
    let hub = StateHub(clock: ManualClock(now: 0))
    let provider = FixedProvider(topic: "audio", permission: "media.control")
    await hub.add(provider)
    let stream = try await hub.subscribe(try subscription(["audio"]), context: context(["media.control"]))
    provider.value = 2
    provider.continuation.yield()
    var iterator = stream.events.makeAsyncIterator()
    #expect((await iterator.next() as? StateSnapshot)?.values["audio.value"] == .number(2))
}

/// A hung integration doesn't hold the others back (roadmap Phase 5).
@Test func aSlowProviderIsSkipped() async throws {
    let hub = StateHub(providerTimeout: 0.2)
    await hub.add(FixedProvider(topic: "audio", permission: "media.control"))
    await hub.add(FixedProvider(topic: "developer", permission: "developer.status.read", delay: 30))
    let started = Date()
    let stream = try await hub.subscribe(try subscription(["audio", "developer"]), context: context(["media.control", "developer.status.read"]))
    #expect(Date().timeIntervalSince(started) < 2)
    #expect((stream.first as? StateSnapshot)?.values == ["audio.value": .number(1)])
}
