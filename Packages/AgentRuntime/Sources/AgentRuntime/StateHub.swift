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

/// Owns `state.subscribe`: merges the providers' topics, filters them by
/// the device's grants, and streams the newest full state on every change
/// (and every 10 s, in case a change notification was missed).
public actor StateHub: StreamingOperationHandler {
    private var providers: [any StateProvider] = []
    private var subscribers: [UUID: (topics: Set<String>, continuation: AsyncStream<any BridgeBody>.Continuation)] = [:]
    private var watchers: [Task<Void, Never>] = []
    private let clock: any BridgeClock
    private let refresh: TimeInterval
    /// How long one provider may take before it is skipped (a hung
    /// integration must not stall the others, roadmap Phase 5).
    private let providerTimeout: TimeInterval

    public init(clock: any BridgeClock = SystemClock(), refresh: TimeInterval = 10, providerTimeout: TimeInterval = 3) {
        self.clock = clock
        self.refresh = refresh
        self.providerTimeout = providerTimeout
    }

    public nonisolated var policies: [OperationPolicy] {
        [OperationPolicy(.stateSubscribe, kind: .read, permission: nil),
         OperationPolicy(.stateSnapshot, kind: .read, permission: nil)]
    }

    public func add(_ provider: any StateProvider) {
        providers.append(provider)
        Log.runtime.info("State provider added (topics: \(provider.topics.keys.sorted().joined(separator: ", "), privacy: .public))")
        let changes = provider.changes
        watchers.append(Task { [weak self] in
            for await _ in changes { await self?.publish() }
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
        subscribers[id] = (topics, continuation)
        Log.runtime.info("State subscriber \(id.uuidString, privacy: .public) added (topics: \(topics.sorted().joined(separator: ", "), privacy: .public); \(self.subscribers.count, privacy: .public) total)")
        continuation.onTermination = { _ in Task { await self.remove(id) } }
        startRefresh()
        return OperationStream(first: await snapshot(topics), events: events)
    }

    public var subscriberCount: Int { subscribers.count }

    /// Sends the current state to every subscriber.
    public func publish() async {
        for (_, subscriber) in subscribers {
            subscriber.continuation.yield(await snapshot(subscriber.topics))
        }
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
        var values: [String: StateItem] = [:]
        for provider in providers {
            for topic in topics where provider.topics[topic] != nil {
                let part = await Self.read(provider, topic, timeout: providerTimeout, clock: clock)
                values.merge(part) { _, new in new }
            }
        }
        return StateSnapshot(values: values)
    }

    /// One provider's values, or nothing if it doesn't answer in time.
    static func read(_ provider: any StateProvider, _ topic: String, timeout: TimeInterval, clock: any BridgeClock) async -> [String: StateItem] {
        let result = Box()
        let reader = Task { result.set(await provider.values(for: topic)) }
        let deadline = Task {
            try? await clock.sleep(for: timeout)
            if result.set([:]) {
                Log.runtime.error("State provider for topic \(topic, privacy: .public) didn't answer within \(timeout, privacy: .public) s; skipped")
            }
        }
        let values = await result.wait()
        reader.cancel()
        deadline.cancel()
        return values
    }

    private func remove(_ id: UUID) {
        guard subscribers.removeValue(forKey: id) != nil else { return }
        Log.runtime.info("State subscriber \(id.uuidString, privacy: .public) removed (\(self.subscribers.count, privacy: .public) left)")
    }

    private var refresher: Task<Void, Never>?

    private func startRefresh() {
        guard refresher == nil else { return }
        let clock = self.clock, refresh = self.refresh
        refresher = Task { [weak self] in
            while !Task.isCancelled {
                try? await clock.sleep(for: refresh)
                await self?.publish()
            }
        }
    }

    /// First value wins; `wait` returns it.
    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var value: [String: StateItem]?
        private var waiter: CheckedContinuation<[String: StateItem], Never>?

        /// True when this call set the value (it came first).
        @discardableResult
        func set(_ new: [String: StateItem]) -> Bool {
            let (first, continuation): (Bool, CheckedContinuation<[String: StateItem], Never>?) = lock.withLock {
                guard value == nil else { return (false, nil) }
                value = new
                defer { waiter = nil }
                return (true, waiter)
            }
            continuation?.resume(returning: new)
            return first
        }

        func wait() async -> [String: StateItem] {
            await withCheckedContinuation { continuation in
                let ready: [String: StateItem]? = lock.withLock {
                    if let value { return value }
                    waiter = continuation
                    return nil
                }
                if let ready { continuation.resume(returning: ready) }
            }
        }
    }
}
