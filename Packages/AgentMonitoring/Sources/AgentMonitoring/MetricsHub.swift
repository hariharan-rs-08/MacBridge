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
    private static let signposter = OSSignposter(logger: Log.monitoring)
    private let clock: any BridgeClock
    private var subscribers: [UUID: Subscriber] = [:]
    private var samplers: [MetricGroup: (interval: TimeInterval, task: Task<Void, Never>)] = [:]
    /// Last values per group, so a new subscriber starts with something.
    private var lastValues: [MetricGroup: [MetricValue]] = [:]
    /// When each group's `lastValues` were read (`MetricsSnapshot.sampledAt`).
    private var readAt: [MetricGroup: Date] = [:]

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
            values += await current(group)
        }
        Log.monitoring.debug("metrics.snapshot: \(Self.names(groups), privacy: .public), \(values.count, privacy: .public) values")
        return MetricsSnapshot(capturedAt: Date(), values: values, sampledAt: times(of: groups))
    }

    /// `metrics.subscribe`.
    public func subscribe(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> OperationStream {
        let groups = try Self.groups(in: request)
        let profile = request.body(as: MetricsSubscription.self)?.profile ?? .balanced
        let id = UUID()
        let (events, continuation) = AsyncStream.makeStream(of: (any BridgeBody).self, bufferingPolicy: .bufferingNewest(1))
        var subscriber = Subscriber(groups: groups, profile: profile, continuation: continuation)
        for group in groups.sorted(by: { $0.rawValue < $1.rawValue }) {
            for value in await current(group) { subscriber.latest[value.id] = value }
        }
        subscribers[id] = subscriber
        Log.monitoring.info("Metrics subscriber \(id.uuidString, privacy: .public) added: \(Self.names(groups), privacy: .public), profile \(profile.rawValue, privacy: .public) (\(self.subscribers.count, privacy: .public) total)")
        continuation.onTermination = { _ in
            Task { await self.remove(id) }
        }
        reschedule()
        return OperationStream(first: snapshot(subscriber), events: events)
    }

    /// The newest value of one metric, reading its group if nobody samples
    /// it (automation triggers and conditions).
    public func current(_ metric: String) -> Double? {
        guard let group = MetricGroup(metricID: metric) else { return nil }
        if samplers[group] == nil { remember(reader.read(group), for: group) }
        return lastValues[group]?.first { $0.id == metric }?.value?.number
    }

    /// The values to start with: the sampler's newest while one runs;
    /// otherwise a fresh read (values kept from before could be an hour
    /// old). A rate needs two reads, so the first one is followed by a
    /// second 0.3 s later instead of showing "unavailable".
    private func current(_ group: MetricGroup) async -> [MetricValue] {
        if samplers[group] != nil, let values = lastValues[group] { return values }
        var values = reader.read(group)
        if values.contains(where: { $0.availability == .unsupported && $0.value == nil }),
           SystemMetricReader.rateGroups.contains(group) {
            try? await Task.sleep(for: .milliseconds(300))
            if samplers[group] != nil, let sampled = lastValues[group] { return sampled }
            values = reader.read(group)
        }
        remember(values, for: group)
        return values
    }

    private func remember(_ values: [MetricValue], for group: MetricGroup) {
        lastValues[group] = values
        readAt[group] = Date()
    }

    private func times(of groups: Set<MetricGroup>) -> [String: Date] {
        Dictionary(uniqueKeysWithValues: groups.compactMap { group in readAt[group].map { (group.rawValue, $0) } })
    }

    /// Reads `group` now and sends it to its subscribers, instead of at the
    /// next tick (a power source change). With nobody subscribed, the next
    /// subscriber reads it fresh.
    public func sampleNow(_ group: MetricGroup) {
        guard samplers[group] != nil else {
            lastValues[group] = nil
            return
        }
        Log.monitoring.debug("Sampling \(group.rawValue, privacy: .public) now (change reported by macOS)")
        sample(group)
    }

    /// Groups being sampled now, and how often (for tests and diagnostics).
    public var activeSamplers: [MetricGroup: TimeInterval] { samplers.mapValues(\.interval) }
    public var subscriberCount: Int { subscribers.count }

    private func remove(_ id: UUID) {
        subscribers[id] = nil
        Log.monitoring.info("Metrics subscriber \(id.uuidString, privacy: .public) removed (\(self.subscribers.count, privacy: .public) left)")
        reschedule()
    }

    /// Starts, retimes or stops the per-group samplers to match subscribers.
    private func reschedule() {
        let wasSampling = !samplers.isEmpty
        defer {
            if !wasSampling, !samplers.isEmpty {
                Log.monitoring.notice("Metrics hub started sampling")
            } else if wasSampling, samplers.isEmpty {
                Log.monitoring.notice("Metrics hub stopped sampling (no subscribers)")
            }
        }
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
            Log.monitoring.info("Sampler \(group.rawValue, privacy: .public) stopped (was every \(sampler.interval, privacy: .public) s)")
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
            Log.monitoring.info("Sampler \(group.rawValue, privacy: .public) started, every \(interval, privacy: .public) s")
        }
    }

    private func sample(_ group: MetricGroup) {
        let state = Self.signposter.beginInterval("sample", "\(group.rawValue, privacy: .public)")
        let values = reader.read(group)
        Self.signposter.endInterval("sample", state)
        // Metrics of an interface or volume that went away: dropped, not
        // kept with their last value.
        let gone = Set((lastValues[group] ?? []).map(\.id)).subtracting(values.map(\.id))
        remember(values, for: group)
        for (id, var subscriber) in subscribers where subscriber.groups.contains(group) {
            for metric in gone { subscriber.latest[metric] = nil }
            for value in values { subscriber.latest[value.id] = value }
            subscribers[id] = subscriber
            subscriber.continuation.yield(snapshot(subscriber))
        }
    }

    private func snapshot(_ subscriber: Subscriber) -> MetricsSnapshot {
        MetricsSnapshot(capturedAt: Date(), values: subscriber.latest.values.sorted { $0.id < $1.id }, sampledAt: times(of: subscriber.groups))
    }

    private static func groups(in request: IncomingMessage) throws(WireError) -> Set<MetricGroup> {
        let groups = Set(request.body(as: MetricsSubscription.self)?.groups.filter { $0 != .unknown } ?? [])
        guard !groups.isEmpty else {
            Log.monitoring.info("Metrics request rejected: no known metric group")
            throw WireError(code: .invalidInput, message: "Choose at least one metric group.")
        }
        return groups
    }

    private static func names(_ groups: Set<MetricGroup>) -> String {
        groups.map(\.rawValue).sorted().joined(separator: ",")
    }
}
