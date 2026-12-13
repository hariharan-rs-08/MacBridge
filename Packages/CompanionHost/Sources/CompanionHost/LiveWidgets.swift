import BridgeProtocol
import CompanionRenderer
import CompanionSession
import Foundation
import Observation

/// The dashboard's data (ADR-020): the agent's catalog, checked for this
/// renderer, and the metric values its widgets are bound to.
@MainActor
@Observable
public final class LiveWidgets: WidgetDataSource {
    public private(set) var report: CatalogReport?
    public private(set) var problem: String?
    private var samples: [String: MetricSample] = [:]
    private var availableOperations: Set<String> = []
    private var pending: Set<String> = []
    /// The newest change waiting while the same operation is in flight
    /// (S5 finding 6: fast repeats send only the latest).
    private var queued: [String: (action: ActionRef, value: ParamValue?, row: Row?)] = [:]
    /// Agent time of the newest snapshot, and the offset to the agent clock.
    public private(set) var lastSnapshotAt: Date?
    private var clockOffset: TimeInterval = 0
    private var session: CompanionSession?
    private var cachedVersion: Int?
    private var metricsTask: Task<Void, Never>?
    public static let historyLength = 120

    public init() {}

    /// The widgets to show, in catalog order.
    public var widgets: [ValidatedWidget] { report?.widgets ?? [] }

    /// Loads the catalog and subscribes to its metrics. Called on every
    /// (re)connect; the catalog is fetched again only if it changed.
    public func connected(to session: CompanionSession, capabilities: [CapabilityDescriptor]) async {
        let first = self.session !== session
        self.session = session
        availableOperations = Set(capabilities.filter { $0.availability == .available }.map(\.id.rawValue))
        clockOffset = await session.agentClockOffset ?? 0
        do {
            let answer = try await session.request(.uiCatalog,
                                                   UICatalogRequest(rendererLevel: CompanionRendererModule.rendererLevel, cachedVersion: cachedVersion),
                                                   as: UICatalog.self)
            if let definition = answer.definition {
                report = CatalogLoader.load(Data(definition.utf8), rendererLevel: CompanionRendererModule.rendererLevel,
                                            availableOperations: availableOperations)
                cachedVersion = report?.catalogError == nil ? answer.catalogVersion : nil
                problem = report?.catalogError
            }
        } catch {
            problem = "Couldn't load widgets from the Mac."
        }
        let groups = Set(boundMetrics.compactMap(MetricGroup.init(metricID:)))
        if first || metricsTask == nil || groups != subscribedGroups { subscribeMetrics(session) }
    }

    /// Forget everything (another Mac, or forgotten).
    public func reset() {
        metricsTask?.cancel()
        metricsTask = nil
        session = nil
        report = nil
        samples = [:]
        cachedVersion = nil
        lastSnapshotAt = nil
    }

    /// Seconds since the newest values, by the agent's clock (docs 4.11).
    public func secondsSinceUpdate(now: Date = Date()) -> TimeInterval? {
        lastSnapshotAt.map { now.addingTimeInterval(clockOffset).timeIntervalSince($0) }
    }

    /// Values older than 3 sampling intervals (2 s, Balanced) are stale.
    public func isStale(now: Date = Date()) -> Bool {
        (secondsSinceUpdate(now: now) ?? 0) > 6
    }

    // MARK: - Metrics

    var boundMetrics: Set<String> {
        var metrics = Set<String>()
        func visit(_ node: UINode) {
            switch node {
            case let .value(n): add(n.bind)
            case let .gauge(n): add(n.bind)
            case let .chart(n): add(n.bind)
            case let .slider(n): add(n.bind)
            case let .progress(n): add(n.bind)
            case let .badge(n): if let bind = n.bind { add(bind) }
            default: break
            }
            node.children.forEach(visit)
        }
        func add(_ binding: DataBinding) { if case let .metric(id) = binding { metrics.insert(id) } }
        for widget in widgets {
            switch widget.status {
            case let .ready(node), let .fallback(node): visit(node)
            default: break
            }
        }
        return metrics
    }

    private var subscribedGroups: Set<MetricGroup> = []

    private func subscribeMetrics(_ session: CompanionSession) {
        metricsTask?.cancel()
        let groups = Set(boundMetrics.compactMap(MetricGroup.init(metricID:)))
        subscribedGroups = groups
        guard !groups.isEmpty else { return }
        metricsTask = Task { [weak self] in
            let stream = await session.subscribe(.metricsSubscribe,
                                                 MetricsSubscription(groups: groups.sorted { $0.rawValue < $1.rawValue }, profile: .balanced))
            for await message in stream {
                guard let snapshot = message.body(as: MetricsSnapshot.self) else { continue }
                self?.apply(snapshot)
            }
        }
    }

    func apply(_ snapshot: MetricsSnapshot) {
        lastSnapshotAt = snapshot.capturedAt
        for value in snapshot.values {
            guard value.availability == .available, let reading = value.value else { continue }
            if case let .level(text) = reading {
                levels[value.id] = text
                continue
            }
            guard let number = reading.number else { continue }
            var sample = samples[value.id] ?? MetricSample(value: number, history: [])
            sample.value = number
            sample.history.append(number)
            if sample.history.count > Self.historyLength { sample.history.removeFirst(sample.history.count - Self.historyLength) }
            sample.at = snapshot.capturedAt
            samples[value.id] = sample
        }
    }

    /// Text readings ("normal", "nominal") for badges.
    private var levels: [String: String] = [:]

    // MARK: - WidgetDataSource

    public func sample(for metric: String) -> MetricSample? { samples[metric] }

    public func state(for path: String) -> StateValue? {
        levels[path].map(StateValue.text)
    }

    public func isAvailable(_ operation: String) -> Bool { availableOperations.contains(operation) }

    public func isPending(_ operation: String) -> Bool { pending.contains(operation) }

    public func perform(_ action: ActionRef, controlValue: ParamValue?, row: Row?) {
        guard let session, isAvailable(action.op) else { return }
        guard !pending.contains(action.op) else {
            queued[action.op] = (action, controlValue, row)
            return
        }
        pending.insert(action.op)
        let params = ActionParams(action.resolvedParams(controlValue: controlValue, row: row))
        Task {
            try? await session.call(OperationID(rawValue: action.op), params, idem: UUID())
            self.finished(action.op)
        }
    }

    private func finished(_ op: String) {
        pending.remove(op)
        if let next = queued.removeValue(forKey: op) {
            perform(next.action, controlValue: next.value, row: next.row)
        }
    }
}

extension LiveWidgets {
    /// Screenshots and UI tests: a small catalog with moving values, no Mac.
    public func loadDemo() {
        let usage = [Threshold(atLeast: 70, level: .warning), Threshold(atLeast: 90, level: .critical)]
        let catalog = WidgetCatalog(catalogVersion: 1, widgets: [
            WidgetDefinition(id: "cpu.overview", title: "CPU", root: .stack(StackNode(axis: .vertical, spacing: .small, children: [
                .gauge(GaugeNode(label: "CPU", bind: .metric("cpu.total"), range: [0, 100], format: .percent, thresholds: usage)),
                .chart(ChartNode(label: "CPU history", bind: .metric("cpu.total"), kind: .area, windowSeconds: 60, range: [0, 100], format: .percent)),
            ]))),
            WidgetDefinition(id: "memory.overview", title: "Memory", root: .stack(StackNode(axis: .vertical, spacing: .small, children: [
                .progress(ProgressNode(label: "Used", bind: .metric("memory.usedPercent"), range: [0, 100], format: .percent)),
                .value(ValueNode(label: "Memory used", bind: .metric("memory.used"), format: .bytes)),
                .badge(BadgeNode(bind: .state("memory.pressure"))),
            ]))),
        ])
        if let message = try? UICatalog.encoding(catalog), let definition = message.definition {
            report = CatalogLoader.load(Data(definition.utf8), rendererLevel: CompanionRendererModule.rendererLevel)
        }
        let cpu = (0..<40).map { 35 + 20 * sin(Double($0) / 4) }
        for value in cpu {
            apply(MetricsSnapshot(capturedAt: Date(), values: [
                MetricValue(id: "cpu.total", value: .percent(value), source: "demo"),
                MetricValue(id: "memory.usedPercent", value: .percent(68), source: "demo"),
                MetricValue(id: "memory.used", value: .bytes(11 << 30), source: "demo"),
                MetricValue(id: "memory.pressure", value: .level("normal"), source: "demo"),
            ]))
        }
    }
}
