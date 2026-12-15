import BridgeProtocol
import CompanionRenderer
import CompanionSession
import CompanionStore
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
    private var queued: [String: (action: ActionRef, value: ParamValue?, row: Row?, confirmed: Bool)] = [:]
    /// Agent time of the newest snapshot, and the offset to the agent clock.
    public private(set) var lastSnapshotAt: Date?
    private var clockOffset: TimeInterval = 0
    private var session: CompanionSession?
    private var cachedVersion: Int?
    private var metricsTask: Task<Void, Never>?
    private var stateTask: Task<Void, Never>?
    private var subscribedTopics: Set<String> = []
    /// Agent state widgets bind to (`state.subscribe`), by path.
    private var states: [String: StateItem] = [:]
    /// Operations that need the native confirmation sheet (docs 6.7).
    private var needsConfirmation: Set<String> = []
    /// An action waiting for the user's confirmation (UX I9).
    public private(set) var confirmationRequest: ConfirmationRequest?
    /// The last action the Mac refused, shown briefly.
    public private(set) var lastActionError: String?

    public struct ConfirmationRequest: Identifiable, Sendable {
        public let id = UUID()
        public let action: ActionRef
        public let value: ParamValue?
        public let row: Row?
        /// What the sheet says ("Quit Safari?").
        public let title: String
    }
    public static let historyLength = 120
    /// Keeps the catalog so widgets draw before the connection (docs 4.14).
    var cache: CompanionCache?
    private var agentID: UUID?

    public init() {}

    /// Draws the cached catalog for a Mac until the live one arrives.
    func showCached(for agentID: UUID) {
        self.agentID = agentID
        guard report == nil, let entry = cache?.load(agentID), let definition = entry.catalogDefinition else { return }
        report = CatalogLoader.load(Data(definition.utf8), rendererLevel: CompanionRendererModule.rendererLevel)
        cachedVersion = entry.catalogVersion
        Log.widgets.info("Showing the cached catalog (version \(entry.catalogVersion ?? -1, privacy: .public), \(self.report?.widgets.count ?? 0, privacy: .public) widgets)")
    }

    /// The validated widget for a dashboard entry, by catalog ID.
    public func widget(kind: String) -> ValidatedWidget? {
        widgets.first { $0.id == kind }
    }

    /// The widgets to show, in catalog order.
    public var widgets: [ValidatedWidget] { report?.widgets ?? [] }

    /// Loads the catalog and subscribes to its metrics. Called on every
    /// (re)connect; the catalog is fetched again only if it changed.
    public func connected(to session: CompanionSession, capabilities: [CapabilityDescriptor]) async {
        let first = self.session !== session
        self.session = session
        availableOperations = Set(capabilities.filter { $0.availability == .available }.map(\.id.rawValue))
        needsConfirmation = Set(capabilities.filter(\.requiresConfirmation).map(\.id.rawValue))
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
                if let catalogError = report?.catalogError {
                    Log.widgets.error("Catalog version \(answer.catalogVersion, privacy: .public) rejected: \(catalogError, privacy: .public)")
                } else {
                    Log.widgets.info("Catalog version \(answer.catalogVersion, privacy: .public) loaded: \(self.report?.widgets.count ?? 0, privacy: .public) widgets")
                }
                if report?.catalogError == nil, let agentID {
                    cache?.update(agentID) { $0.catalogVersion = answer.catalogVersion; $0.catalogDefinition = definition }
                }
            } else if let current = report, current.catalogVersion != nil {
                // Unchanged: re-check the cached definitions against today's capabilities.
                Log.widgets.info("Catalog unchanged (cached version still current)")
                report = current
            }
        } catch {
            Log.widgets.error("Couldn't load the catalog: \(String(describing: error), privacy: .public)")
            problem = "Couldn't load widgets from the Mac."
        }
        let groups = Set(boundMetrics.compactMap(MetricGroup.init(metricID:)))
        if first || metricsTask == nil || groups != subscribedGroups { subscribeMetrics(session) }
        let topics = boundTopics
        if first || stateTask == nil || topics != subscribedTopics { subscribeState(session, topics) }
    }

    /// Forget everything (another Mac, or forgotten).
    public func reset() {
        Log.widgets.debug("Widgets reset")
        agentID = nil
        metricsTask?.cancel()
        metricsTask = nil
        stateTask?.cancel()
        stateTask = nil
        states = [:]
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

    // MARK: - State

    /// State topics the widgets use: the first part of each bound path
    /// ("audio.volume" -> "audio").
    var boundTopics: Set<String> {
        var paths = Set<String>()
        func add(_ binding: DataBinding) {
            switch binding {
            case let .state(path), let .collection(path): paths.insert(path)
            default: break
            }
        }
        func visit(_ node: UINode) {
            switch node {
            case let .value(n): add(n.bind)
            case let .slider(n): add(n.bind)
            case let .toggle(n): add(n.bind)
            case let .progress(n): add(n.bind)
            case let .badge(n): if let bind = n.bind { add(bind) }
            case let .list(n): add(n.bind)
            case let .picker(n): add(n.bind); add(n.options)
            default: break
            }
            node.children.forEach(visit)
        }
        for widget in widgets {
            switch widget.status {
            case let .ready(node), let .fallback(node): visit(node)
            default: break
            }
        }
        return Set(paths.compactMap { $0.split(separator: ".").first.map(String.init) })
    }

    private func subscribeState(_ session: CompanionSession, _ topics: Set<String>) {
        stateTask?.cancel()
        subscribedTopics = topics
        let topicList = topics.sorted().joined(separator: ", ")
        Log.widgets.info("State subscription: [\(topicList, privacy: .public)]")
        guard !topics.isEmpty else { return }
        stateTask = Task { [weak self] in
            let stream = await session.subscribe(.stateSubscribe, StateSubscription(topics: topics.sorted()))
            for await message in stream {
                guard let snapshot = message.body(as: StateSnapshot.self) else { continue }
                self?.states = snapshot.values
            }
        }
    }

    /// Test hook: applies a state snapshot as if it came from the Mac.
    func applyState(_ snapshot: StateSnapshot) { states = snapshot.values }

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
        let groupList = groups.map(\.rawValue).sorted().joined(separator: ", ")
        Log.widgets.info("Metrics subscription: [\(groupList, privacy: .public)]")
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
        if let item = states[path] {
            return switch item {
            case let .number(value): .number(value)
            case let .bool(value): .bool(value)
            case let .text(value): .text(value)
            case let .rows(rows): .rows(rows.map(Row.init))
            }
        }
        return levels[path].map(StateValue.text)
    }

    public func collection(for id: String) -> [Row] {
        if case let .rows(rows)? = states[id] { return rows.map(Row.init) }
        return []
    }

    public func isAvailable(_ operation: String) -> Bool { availableOperations.contains(operation) }

    public func isPending(_ operation: String) -> Bool { pending.contains(operation) }

    public func perform(_ action: ActionRef, controlValue: ParamValue?, row: Row?) {
        guard session != nil, isAvailable(action.op) else {
            Log.widgets.info("Action \(action.op, privacy: .public) ignored: \(self.session == nil ? "not connected" : "not available on this Mac", privacy: .public)")
            return
        }
        if needsConfirmation.contains(action.op) {
            Log.widgets.info("Action \(action.op, privacy: .public) needs confirmation")
            confirmationRequest = ConfirmationRequest(action: action, value: controlValue, row: row,
                                                      title: Self.confirmationTitle(action, row))
            return
        }
        send(action, controlValue: controlValue, row: row, confirmed: false)
    }

    /// The user confirmed in the native sheet (with Face ID or the passcode).
    public func confirm() {
        guard let request = confirmationRequest else { return }
        confirmationRequest = nil
        Log.widgets.info("Action \(request.action.op, privacy: .public) confirmed")
        send(request.action, controlValue: request.value, row: request.row, confirmed: true)
    }

    public func cancelConfirmation() {
        if let op = confirmationRequest?.action.op { Log.widgets.info("Action \(op, privacy: .public) not confirmed") }
        confirmationRequest = nil
    }

    static func confirmationTitle(_ action: ActionRef, _ row: Row?) -> String {
        let name: String? = if case let .string(label)? = row?["label"] { label } else { nil }
        switch action.op {
        case "processes.quit": return "Quit \(name ?? "this app") on the Mac?"
        default: return "Do this on the Mac?"
        }
    }

    private func send(_ action: ActionRef, controlValue: ParamValue?, row: Row?, confirmed: Bool) {
        guard let session else { return }
        guard !pending.contains(action.op) else {
            Log.widgets.debug("Action \(action.op, privacy: .public) queued behind one in flight")
            queued[action.op] = (action, controlValue, row, confirmed)
            return
        }
        pending.insert(action.op)
        var values = action.resolvedParams(controlValue: controlValue, row: row)
        if confirmed { values["confirmed"] = .bool(true) }
        let params = ActionParams(values)
        let op = action.op
        Log.widgets.info("Action \(op, privacy: .public) sent")
        Task {
            do throws(CompanionSession.RequestError) {
                try await session.call(OperationID(rawValue: action.op), params, idem: UUID())
                Log.widgets.info("Action \(op, privacy: .public) succeeded")
                self.lastActionError = nil
            } catch {
                Log.widgets.error("Action \(op, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                if case let .refused(wire) = error { self.lastActionError = wire.message } else { self.lastActionError = "The Mac didn't answer." }
            }
            self.finished(action.op)
        }
    }

    private func finished(_ op: String) {
        pending.remove(op)
        if let next = queued.removeValue(forKey: op) {
            send(next.action, controlValue: next.value, row: next.row, confirmed: next.confirmed)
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
