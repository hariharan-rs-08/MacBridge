import AgentRuntime
import BridgeCore
import BridgeProtocol
import Foundation
import os

/// The shared samplers and the metric operations (docs 4.8, 4.9).
///
/// - One sampler per group, at the fastest interval any subscriber asked
///   for; it stops when nobody subscribes to the group.
/// - Every subscriber gets a snapshot holding the newest value of each
///   metric in its groups, on a newest-only stream: a slow client skips
///   values instead of queueing them.
public actor MetricsHub: StreamingOperationHandler {
    private struct Subscriber {
        let groups: Set<MetricGroup>
        let profile: SamplingProfile
        let continuation: AsyncStream<any BridgeBody>.Continuation
        var latest: [String: MetricValue] = [:]
    }

    private let reader: any MetricReader
    /// Instruments: each group's sample shows as an interval (roadmap Phase 2).
    private static let signposter = OSSignposter(subsystem: "com.macbridge.agent", category: "metrics")
    private let clock: any BridgeClock
    private var subscribers: [UUID: Subscriber] = [:]
    private var samplers: [MetricGroup: (interval: TimeInterval, task: Task<Void, Never>)] = [:]
    /// Last values per group, so a new subscriber starts with something.
    private var lastValues: [MetricGroup: [MetricValue]] = [:]

    public init(reader: any MetricReader = SystemMetricReader(), clock: any BridgeClock = SystemClock()) {
        self.reader = reader
        self.clock = clock
    }

    public nonisolated var policies: [OperationPolicy] {
        [
            OperationPolicy(.metricsSubscribe, kind: .read, permission: .metricsRead),
            OperationPolicy(.metricsSnapshot, kind: .read, permission: .metricsRead),
        ]
    }

    /// `metrics.snapshot`: one reading of the asked groups now.
    public func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        let groups = try Self.groups(in: request)
        var values: [MetricValue] = []
        for group in groups.sorted(by: { $0.rawValue < $1.rawValue }) {
            let read = lastValues[group] ?? reader.read(group)
            lastValues[group] = read
            values += read
        }
        return MetricsSnapshot(capturedAt: Date(), values: values)
    }

    /// `metrics.subscribe`.
    public func subscribe(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> OperationStream {
        let groups = try Self.groups(in: request)
        let profile = request.body(as: MetricsSubscription.self)?.profile ?? .balanced
        let id = UUID()
        let (events, continuation) = AsyncStream.makeStream(of: (any BridgeBody).self, bufferingPolicy: .bufferingNewest(1))
        var subscriber = Subscriber(groups: groups, profile: profile, continuation: continuation)
        for group in groups {
            let values = lastValues[group] ?? reader.read(group)
            lastValues[group] = values
            for value in values { subscriber.latest[value.id] = value }
        }
        subscribers[id] = subscriber
        continuation.onTermination = { _ in
            Task { await self.remove(id) }
        }
        reschedule()
        return OperationStream(first: Self.snapshot(subscriber), events: events)
    }

    /// The newest value of one metric, reading its group if nobody samples
    /// it (automation triggers and conditions).
    public func current(_ metric: String) -> Double? {
        guard let group = MetricGroup(metricID: metric) else { return nil }
        if samplers[group] == nil { lastValues[group] = reader.read(group) }
        return lastValues[group]?.first { $0.id == metric }?.value?.number
    }

    /// Groups being sampled now, and how often (for tests and diagnostics).
    public var activeSamplers: [MetricGroup: TimeInterval] { samplers.mapValues(\.interval) }
    public var subscriberCount: Int { subscribers.count }

    private func remove(_ id: UUID) {
        subscribers[id] = nil
        reschedule()
    }

    /// Starts, retimes or stops the per-group samplers to match subscribers.
    private func reschedule() {
        var wanted: [MetricGroup: TimeInterval] = [:]
        for subscriber in subscribers.values {
            for group in subscriber.groups {
                let interval = subscriber.profile.interval(for: group)
                wanted[group] = min(wanted[group] ?? interval, interval)
            }
        }
        for (group, sampler) in samplers where wanted[group] != sampler.interval {
            sampler.task.cancel()
            samplers[group] = nil
        }
        for (group, interval) in wanted where samplers[group] == nil {
            let clock = self.clock
            let task = Task {
                while !Task.isCancelled {
                    try? await clock.sleep(for: interval)
                    guard !Task.isCancelled else { return }
                    await self.sample(group)
                }
            }
            samplers[group] = (interval, task)
        }
    }

    private func sample(_ group: MetricGroup) {
        let state = Self.signposter.beginInterval("sample", "\(group.rawValue, privacy: .public)")
        let values = reader.read(group)
        Self.signposter.endInterval("sample", state)
        lastValues[group] = values
        for (id, var subscriber) in subscribers where subscriber.groups.contains(group) {
            for value in values { subscriber.latest[value.id] = value }
            subscribers[id] = subscriber
            subscriber.continuation.yield(Self.snapshot(subscriber))
        }
    }

    private static func snapshot(_ subscriber: Subscriber) -> MetricsSnapshot {
        MetricsSnapshot(capturedAt: Date(), values: subscriber.latest.values.sorted { $0.id < $1.id })
    }

    private static func groups(in request: IncomingMessage) throws(WireError) -> Set<MetricGroup> {
        let groups = Set(request.body(as: MetricsSubscription.self)?.groups.filter { $0 != .unknown } ?? [])
        guard !groups.isEmpty else { throw WireError(code: .invalidInput, message: "Choose at least one metric group.") }
        return groups
    }
}
