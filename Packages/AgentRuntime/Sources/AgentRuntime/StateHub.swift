import BridgeCore
import BridgeProtocol
import Foundation

/// A source of agent state for `state.subscribe` (docs 4.3): one or more
/// topics, each needing any one of a set of permissions.
public protocol StateProvider: Sendable {
    /// Topic -> the permissions that let a device see it (any one).
    var topics: [String: Set<PermissionID>] { get }
    /// Current values of one topic, keyed by path ("audio.volume").
    func values(for topic: String) async -> [String: StateItem]
    /// Fires when any of the provider's state changes.
    var changes: AsyncStream<Void> { get }
}

/// Owns `state.subscribe` and `state.snapshot`: merges the providers' topics,
/// filters them by the device's grants, and streams the newest full state.
///
/// - A provider's change re-reads only that provider's topics, once for all
///   devices. A burst of changes during a read leads to one more read.
/// - Every 10 s all subscribed topics are read again, in case a change
///   notification was missed.
/// - A subscriber gets a snapshot only when its values changed.
/// - A provider that doesn't answer in time keeps its last values. Its read
///   goes on, and the answer is sent when it arrives.
public actor StateHub: StreamingOperationHandler {
    /// One topic of one provider: what is read and remembered.
    private struct Source: Hashable {
        let provider: Int
        let topic: String
    }

    private struct Subscriber {
        let topics: Set<String>
        let continuation: AsyncStream<any BridgeBody>.Continuation
        /// What the device has, so an unchanged state isn't sent again.
        var sent: [String: StateItem]?
    }

    private var providers: [any StateProvider] = []
    private var subscribers: [UUID: Subscriber] = [:]
    private var watchers: [Task<Void, Never>] = []
    private let clock: any BridgeClock
    private let refreshInterval: TimeInterval
    /// How long one provider may take before its last values are used (a hung
    /// integration must not stall the others, roadmap Phase 5).
    private let providerTimeout: TimeInterval

    /// The newest answer of each source, and the read it came from.
    private var values: [Source: (read: Int, items: [String: StateItem])] = [:]
    private var reads = 0
    private var running: Set<Int> = []
    /// Reads past `providerTimeout` that still run: no second one is started
    /// beside them until `lateReadLimit`.
    private var late: [Source: (read: Int, startedAt: TimeInterval, task: Task<Void, Never>)] = [:]
    static let lateReadLimit: TimeInterval = 60

    public init(clock: any BridgeClock = SystemClock(), refresh: TimeInterval = 10, providerTimeout: TimeInterval = 3) {
        self.clock = clock
        self.refreshInterval = refresh
        self.providerTimeout = providerTimeout
    }

    public nonisolated var policies: [OperationPolicy] {
        [OperationPolicy(.stateSubscribe, kind: .read, permission: nil),
         OperationPolicy(.stateSnapshot, kind: .read, permission: nil)]
    }

    public func add(_ provider: any StateProvider) {
        let index = providers.count
        providers.append(provider)
        Log.runtime.info("State provider added (topics: \(provider.topics.keys.sorted().joined(separator: ", "), privacy: .public))")
        let changes = provider.changes
        watchers.append(Task { [weak self] in
            // `changes` keeps one waiting element, so a burst becomes one read.
            for await _ in changes { await self?.providerChanged(index) }
        })
    }

    public func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        let topics = allowed(request.body(as: StateSubscription.self)?.topics ?? [], grants: context.grants)
        return await snapshot(topics)
    }

    public func subscribe(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> OperationStream {
        let topics = allowed(request.body(as: StateSubscription.self)?.topics ?? [], grants: context.grants)
        let id = UUID()
        let (events, continuation) = AsyncStream.makeStream(of: (any BridgeBody).self, bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = Subscriber(topics: topics, continuation: continuation)
        Log.runtime.info("State subscriber \(id.uuidString, privacy: .public) added (topics: \(topics.sorted().joined(separator: ", "), privacy: .public); \(self.subscribers.count, privacy: .public) total)")
        continuation.onTermination = { _ in Task { await self.remove(id) } }
        startRefresh()
        await refresh(sources(for: topics))
        let first = current(topics)
        subscribers[id]?.sent = first
        send(topics)
        return OperationStream(first: StateSnapshot(values: first), events: events)
    }

    public var subscriberCount: Int { subscribers.count }

    /// Reads every subscribed topic again and sends what changed.
    public func publish() async {
        let topics = subscribedTopics
        await refresh(sources(for: topics))
        send(topics)
    }

    private func providerChanged(_ index: Int) async {
        let topics = subscribedTopics.intersection(providers[index].topics.keys)
        guard !topics.isEmpty else { return }       // the next subscriber reads it fresh
        await refresh(topics.map { Source(provider: index, topic: $0) })
        send(topics)
    }

    func allowed(_ requested: [String], grants: Set<PermissionID>) -> Set<String> {
        var result = Set<String>()
        for topic in requested {
            for provider in providers {
                if let needed = provider.topics[topic], !needed.isDisjoint(with: grants) { result.insert(topic) }
            }
        }
        return result
    }

    func snapshot(_ topics: Set<String>) async -> StateSnapshot {
        await refresh(sources(for: topics))
        // Subscribers get it too, so what they have never falls behind `sent`.
        send(topics)
        return StateSnapshot(values: current(topics))
    }

    // MARK: - Values

    private var subscribedTopics: Set<String> { subscribers.values.reduce(into: []) { $0.formUnion($1.topics) } }

    private func sources(for topics: Set<String>) -> [Source] {
        providers.indices.flatMap { index in
            topics.filter { providers[index].topics[$0] != nil }.map { Source(provider: index, topic: $0) }
        }
    }

    private func current(_ topics: Set<String>) -> [String: StateItem] {
        sources(for: topics).reduce(into: [:]) { all, source in
            all.merge(values[source]?.items ?? [:]) { _, new in new }
        }
    }

    private func send(_ topics: Set<String>) {
        for (id, subscriber) in subscribers where !subscriber.topics.isDisjoint(with: topics) {
            guard let sent = subscriber.sent else { continue }      // its first answer is on the way
            let now = current(subscriber.topics)
            guard now != sent else { continue }
            subscribers[id]?.sent = now
            subscriber.continuation.yield(StateSnapshot(values: now))
        }
    }

    // MARK: - Reading

    /// Reads the sources side by side; returns when each has answered or timed out.
    private func refresh(_ sources: [Source]) async {
        await withTaskGroup(of: Void.self) { group in
            for source in sources { group.addTask { await self.refresh(source) } }
        }
    }

    private func refresh(_ source: Source) async {
        if let stuck = late[source] {
            guard clock.now - stuck.startedAt > Self.lateReadLimit else { return }
            Log.runtime.error("State provider for topic \(source.topic, privacy: .public) still hasn't answered; asking again")
            stuck.task.cancel()
            running.remove(stuck.read)
            late[source] = nil
        }
        reads += 1
        let read = reads, startedAt = clock.now
        let clock = self.clock, timeout = providerTimeout
        let provider = providers[source.provider]
        running.insert(read)
        let race = FirstResult()
        let task = Task {
            let items = await provider.values(for: source.topic)
            await self.ended(read, of: source, items, race)
        }
        let deadline = Task {
            try? await clock.sleep(for: timeout)
            race.finish(inTime: false)
        }
        let inTime = await race.wait()
        deadline.cancel()
        if !inTime, running.contains(read) {
            Log.runtime.error("State provider for topic \(source.topic, privacy: .public) didn't answer within \(timeout, privacy: .public) s; keeping its last values")
            late[source] = (read, startedAt, task)
        }
    }

    private func ended(_ read: Int, of source: Source, _ items: [String: StateItem], _ race: FirstResult) {
        guard running.remove(read) != nil else { return }       // given up on
        if late[source]?.read == read { late[source] = nil }
        // Reads can overlap: an older one never replaces a newer answer.
        if read > values[source]?.read ?? 0 { values[source] = (read, items) }
        if !race.finish(inTime: true) { send([source.topic]) }
    }

    private func remove(_ id: UUID) {
        guard subscribers.removeValue(forKey: id) != nil else { return }
        Log.runtime.info("State subscriber \(id.uuidString, privacy: .public) removed (\(self.subscribers.count, privacy: .public) left)")
    }

    private var refresher: Task<Void, Never>?

    private func startRefresh() {
        guard refresher == nil else { return }
        let clock = self.clock, interval = refreshInterval
        refresher = Task { [weak self] in
            while !Task.isCancelled {
                try? await clock.sleep(for: interval)
                await self?.publish()
            }
        }
    }

    /// The answer or the deadline, whichever comes first.
    private final class FirstResult: @unchecked Sendable {
        private let lock = NSLock()
        private var inTime: Bool?
        private var waiter: CheckedContinuation<Bool, Never>?

        /// True when this call came first.
        @discardableResult
        func finish(inTime new: Bool) -> Bool {
            let (first, continuation): (Bool, CheckedContinuation<Bool, Never>?) = lock.withLock {
                guard inTime == nil else { return (false, nil) }
                inTime = new
                defer { waiter = nil }
                return (true, waiter)
            }
            continuation?.resume(returning: new)
            return first
        }

        func wait() async -> Bool {
            await withCheckedContinuation { continuation in
                let ready: Bool? = lock.withLock {
                    if let inTime { return inTime }
                    waiter = continuation
                    return nil
                }
                if let ready { continuation.resume(returning: ready) }
            }
        }
    }
}
