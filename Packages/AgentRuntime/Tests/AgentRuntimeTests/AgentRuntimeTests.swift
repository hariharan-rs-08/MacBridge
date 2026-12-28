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
    var delay: TimeInterval
    let changes: AsyncStream<Void>
    let continuation: AsyncStream<Void>.Continuation
    var value: Double = 1
    private let lock = NSLock()
    private var count = 0
    /// How often the hub asked.
    var reads: Int { lock.withLock { count } }

    init(topic: String, permission: PermissionID, delay: TimeInterval = 0) {
        topics = [topic: [permission]]
        self.delay = delay
        (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    }

    func values(for topic: String) async -> [String: StateItem] {
        lock.withLock { count += 1 }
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

/// A provider that times out keeps its last values, and its answer is sent
/// when it arrives.
@Test func aLateProviderKeepsItsLastValues() async throws {
    let hub = StateHub(refresh: 1000, providerTimeout: 0.1)
    let audio = FixedProvider(topic: "audio", permission: "media.control")
    let developer = FixedProvider(topic: "developer", permission: "developer.status.read")
    await hub.add(audio)
    await hub.add(developer)
    let stream = try await hub.subscribe(try subscription(["audio", "developer"]), context: context(["media.control", "developer.status.read"]))
    #expect((stream.first as? StateSnapshot)?.values["developer.value"] == .number(1))

    developer.delay = 0.6
    developer.value = 2
    audio.value = 5
    await hub.publish()
    var iterator = stream.events.makeAsyncIterator()
    let during = try #require(await iterator.next() as? StateSnapshot)
    #expect(during.values == ["audio.value": .number(5), "developer.value": .number(1)])
    let reads = developer.reads
    await hub.publish()
    #expect(developer.reads == reads, "no second read beside the late one")
    let after = try #require(await iterator.next() as? StateSnapshot)
    #expect(after.values["developer.value"] == .number(2))
}

/// One provider's change doesn't read the others, and is read once for all devices.
@Test func aChangeReadsOnlyItsProviderOnce() async throws {
    let hub = StateHub(clock: ManualClock(now: 0))
    let audio = FixedProvider(topic: "audio", permission: "media.control")
    let developer = FixedProvider(topic: "developer", permission: "developer.status.read")
    await hub.add(audio)
    await hub.add(developer)
    var streams: [OperationStream] = []
    for _ in 0..<3 {
        streams.append(try await hub.subscribe(try subscription(["audio", "developer"]), context: context(["media.control", "developer.status.read"])))
    }
    let before = (audio: audio.reads, developer: developer.reads)
    audio.value = 7
    audio.continuation.yield()
    for stream in streams {
        var iterator = stream.events.makeAsyncIterator()
        #expect((await iterator.next() as? StateSnapshot)?.values == ["audio.value": .number(7), "developer.value": .number(1)])
    }
    #expect(audio.reads == before.audio + 1 && developer.reads == before.developer)
}

/// A value another device's `state.snapshot` picked up still reaches everyone.
@Test func aSnapshotsNewValuesReachSubscribers() async throws {
    let hub = StateHub(clock: ManualClock(now: 0))
    let audio = FixedProvider(topic: "audio", permission: "media.control")
    await hub.add(audio)
    let stream = try await hub.subscribe(try subscription(["audio"]), context: context(["media.control"]))
    audio.value = 3
    #expect(await hub.snapshot(["audio"]).values == ["audio.value": .number(3)])
    var iterator = stream.events.makeAsyncIterator()
    #expect((await iterator.next() as? StateSnapshot)?.values["audio.value"] == .number(3))
}

@Test func changesWithoutSubscribersReadNothing() async throws {
    let hub = StateHub(clock: ManualClock(now: 0))
    let audio = FixedProvider(topic: "audio", permission: "media.control")
    await hub.add(audio)
    audio.continuation.yield()
    try await Task.sleep(for: .milliseconds(50))
    #expect(audio.reads == 0)
}
