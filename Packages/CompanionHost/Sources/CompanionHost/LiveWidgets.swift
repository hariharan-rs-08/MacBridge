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
    public private(set) var report: CatalogReport? {
        didSet { historyWindow = Self.longestChart(in: report) }
    }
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
    private var session: (any WidgetSession)?
    /// Goes up on every `reset()`: an answer to a request made before it (for
    /// another Mac) is ignored.
    @ObservationIgnored private var epoch = 0
    private var cachedVersion: Int?
    private var metricsTask: Task<Void, Never>?
    private var stateTask: Task<Void, Never>?
    private var subscribedTopics: Set<String> = []
    /// When each set of topics was last refreshed for a card coming on screen.
    private var lastRefresh: [String: Date] = [:]
    /// The widgets on the dashboards, so bindings that read an option
    /// (`$config.<key>`, level 2) subscribe to what each placed widget
    /// chose. The app sets it when dashboards load or change.
    public var placedWidgets: [DashboardWidget] = [] {
        didSet { if oldValue != placedWidgets { resubscribeIfNeeded() } }
    }
    /// Agent state widgets bind to (`state.subscribe`), by path.
    private var states: [String: StateItem] = [:] {
        // The Mac now says what an action expected: show the Mac's state again.
        didSet { if !expected.isEmpty { expected = expected.filter { states[$0.key] != $0.value.item } } }
    }
    /// Level 6: what actions just sent lead to (`ActionRef.expect`), shown
    /// before the Mac reports it (Play becoming Pause at once).
    private var expected: [String: (item: StateItem, generation: Int)] = [:]
    @ObservationIgnored private var expectations = 0
    /// Operations that need the native confirmation sheet (docs 6.7).
    private var needsConfirmation: Set<String> = []
    /// An action waiting for the user's confirmation (UX I9).
    public private(set) var confirmationRequest: ConfirmationRequest?
    /// Why the last action failed, as a sentence for the line below the
    /// dashboard ("Couldn’t quit Xcode. …", design S14Fail). It stays until
    /// the next action.
    public private(set) var lastActionError: String?
    /// The Mac's name for confirmation copy ("Quit “Xcode” on Studio Mac?");
    /// the controller sets it. Nil reads as "the Mac".
    public var macName: String?
    /// Per row: where its newest action stands (design S14), keyed by
    /// `actionKey(op, rowID)`.
    private var actionStates: [String: ActionState] = [:]
    /// Bumped per action so an old "done" timer doesn't clear a newer state.
    private var actionGeneration: [String: Int] = [:]
    /// Album covers and app icons by operation and id, newest last (at most
    /// `artworkCacheSize`: a few covers and the icons of the app lists).
    @ObservationIgnored private var artworks: [(key: String, data: Data)] = []
    static let artworkCacheSize = 64

    public struct ConfirmationRequest: Identifiable, Sendable {
        public let id = UUID()
        public let action: ActionRef
        public let value: ParamValue?
        public let row: Row?
        /// The sheet's title ("Quit “Xcode” on Studio Mac?").
        public let title: String
        /// The sentence under it ("This happens on Studio Mac. Unsaved work in the app may be lost.").
        public let body: String
        /// The red button, saying what it does ("Quit Xcode").
        public let buttonTitle: String
    }
    /// Seconds of readings kept per metric: the longest chart in the catalog,
    /// at least 5 minutes.
    @ObservationIgnored private(set) var historyWindow: TimeInterval = minimumHistory
    static let minimumHistory: TimeInterval = 300

    static func longestChart(in report: CatalogReport?) -> TimeInterval {
        func longest(_ node: UINode) -> Int {
            let own = if case let .chart(chart) = node { chart.windowSeconds ?? 0 } else { 0 }
            return node.children.reduce(own) { max($0, longest($1)) }
        }
        let windows = (report?.widgets ?? []).flatMap { widget in
            WidgetSize.allCases.compactMap { widget.node(for: $0) }.map(longest)
        }
        return max(minimumHistory, TimeInterval(windows.max() ?? 0))
    }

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
    public func connected(to session: any WidgetSession, capabilities: [CapabilityDescriptor]) async {
        let first = self.session !== session
        self.session = session
        // A missing macOS permission (Accessibility for the media keys) leaves
        // the control enabled: tapping it shows the Mac's answer saying which
        // permission to turn on, and it works as soon as it is on.
        availableOperations = Set(capabilities.filter { $0.availability == .available || $0.availability == .osPermissionRequired }
            .map(\.id.rawValue))
        let missing = capabilities.filter { $0.availability == .osPermissionRequired }.map(\.id.rawValue)
        if !missing.isEmpty {
            Log.widgets.notice("Operations waiting for a macOS permission on the Mac: \(missing.joined(separator: ", "), privacy: .public)")
        }
        needsConfirmation = Set(capabilities.filter(\.requiresConfirmation).map(\.id.rawValue))
        let epoch = self.epoch
        let offset = await session.agentClockOffset ?? 0
        guard epoch == self.epoch else { return }
        clockOffset = offset
        do {
            let answer = try await session.request(.uiCatalog,
                                                   UICatalogRequest(rendererLevel: CompanionRendererModule.rendererLevel, cachedVersion: cachedVersion),
                                                   as: UICatalog.self)
            guard epoch == self.epoch else { return }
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
            guard epoch == self.epoch else { return }
            Log.widgets.error("Couldn't load the catalog: \(String(describing: error), privacy: .public)")
            problem = "Couldn't load widgets from the Mac."
        }
        let groups = Set(boundMetrics.compactMap(MetricGroup.init(metricID:)))
        if first || metricsTask == nil || groups != subscribedGroups { subscribeMetrics(session) }
        let topics = boundTopics
        if first || stateTask == nil || topics != subscribedTopics { subscribeState(session, topics) }
    }

    /// Forget everything (another Mac, or forgotten): nothing of one Mac,
    /// shown or waiting to be sent, may reach the next one.
    public func reset() {
        Log.widgets.debug("Widgets reset")
        epoch += 1
        agentID = nil
        macName = nil
        problem = nil
        metricsTask?.cancel()
        metricsTask = nil
        stateTask?.cancel()
        stateTask = nil
        states = [:]
        expected = [:]
        session = nil
        report = nil
        samples = [:]
        levels = [:]
        cachedVersion = nil
        lastSnapshotAt = nil
        clockOffset = 0
        subscribedGroups = []
        subscribedTopics = []
        lastRefresh = [:]
        artworks = []
        availableOperations = []
        needsConfirmation = []
        confirmationRequest = nil
        queued = [:]
        pending = []
        // `actionGeneration` stays: a "done" timer from before must not match.
        actionStates = [:]
        lastActionError = nil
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

    /// Every tree a widget may draw: its root or fallback and each size's
    /// layout, with the options of each placed copy (and the defaults)
    /// applied, so `$config.` bindings name what is really read.
    var drawnNodes: [UINode] {
        widgets.flatMap { widget -> [UINode] in
            var trees: [UINode] = []
            switch widget.status {
            case let .ready(node), let .fallback(node): trees.append(node)
            default: return []
            }
            if case .ready = widget.status {
                trees += WidgetSize.allCases.compactMap { widget.layouts[$0] }
            }
            guard !widget.options.isEmpty else { return trees }
            var configurations = [widget.resolvedConfiguration([:])]
            for placed in placedWidgets where placed.kind == widget.id {
                let resolved = widget.resolvedConfiguration(placed.configuration)
                if !configurations.contains(resolved) { configurations.append(resolved) }
            }
            return configurations.flatMap { configuration in trees.map { $0.applyingConfig(configuration) } }
        }
    }

    /// State topics the widgets use: the first part of each bound path
    /// ("audio.volume" -> "audio").
    var boundTopics: Set<String> {
        var topics = Set(drawnNodes.flatMap(Self.topics(in:)))
        for widget in widgets {
            for option in widget.options {
                if let from = option.choicesFrom, let topic = Self.topic(of: from) { topics.insert(topic) }
            }
        }
        return topics
    }

    private static func topic(of binding: DataBinding) -> String? {
        switch binding {
        case let .state(path), let .collection(path): path.split(separator: ".").first.map(String.init)
        default: nil
        }
    }

    /// The state topics one tree reads.
    static func topics(in root: UINode) -> Set<String> {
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
            case let .symbol(n): if let bind = n.bind { add(bind) }
            case let .artwork(n): add(n.bind); if let bind = n.labelBind { add(bind) }
            case let .stack(n): if let key = n.whenState?.key { paths.insert(key) }
            case let .gauge(n): add(n.bind)
            case let .list(n):
                add(n.bind)
                if let pinned = n.pinned { paths.insert(pinned.equalsState) }
            case let .picker(n): add(n.bind); add(n.options)
            default: break
            }
            node.children.forEach(visit)
        }
        visit(root)
        return Set(paths.compactMap { $0.split(separator: ".").first.map(String.init) })
    }

    /// A card came on screen: one `state.snapshot` request for its topics,
    /// merged into the current state. At most once per 2 s per set of
    /// topics, so scrolling past a card doesn't ask again and again.
    /// (Never `state.subscribe`: the Mac opens a stream for every one of
    /// those, and they used up the session's 16 subscriptions.)
    public func refreshState(for node: UINode) {
        let topics = Self.topics(in: node).intersection(subscribedTopics)
        guard let session, !topics.isEmpty, isAvailable(OperationID.stateSnapshot.rawValue) else { return }
        let key = topics.sorted().joined(separator: ",")
        let now = Date()
        if let last = lastRefresh[key], now.timeIntervalSince(last) < 2 { return }
        lastRefresh[key] = now
        Log.widgets.debug("Refreshing state on appear: [\(key, privacy: .public)]")
        let epoch = self.epoch
        Task { [weak self] in
            do throws(CompanionSession.RequestError) {
                let snapshot = try await session.request(.stateSnapshot, StateSubscription(topics: topics.sorted()),
                                                         as: StateSnapshot.self)
                guard epoch == self?.epoch else { return }
                self?.states.merge(snapshot.values) { _, new in new }
            } catch {
                Log.widgets.info("State refresh failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Placed widgets changed: subscribe to what their options now read.
    private func resubscribeIfNeeded() {
        guard let session else { return }
        let groups = Set(boundMetrics.compactMap(MetricGroup.init(metricID:)))
        if groups != subscribedGroups { subscribeMetrics(session) }
        let topics = boundTopics
        if topics != subscribedTopics { subscribeState(session, topics) }
    }

    private func subscribeState(_ session: any WidgetSession, _ topics: Set<String>) {
        stateTask?.cancel()
        subscribedTopics = topics
        let topicList = topics.sorted().joined(separator: ", ")
        Log.widgets.info("State subscription: [\(topicList, privacy: .public)]")
        guard !topics.isEmpty else { return }
        stateTask = Task { [weak self] in
            let stream = await session.subscribe(.stateSubscribe, StateSubscription(topics: topics.sorted()))
            for await message in stream {
                guard !Task.isCancelled else { return }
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
        drawnNodes.forEach(visit)
        return metrics
    }

    private var subscribedGroups: Set<MetricGroup> = []

    private func subscribeMetrics(_ session: any WidgetSession) {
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
                guard !Task.isCancelled else { return }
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
            var sample = samples[value.id] ?? MetricSample(value: number)
            sample.record(number, at: snapshot.time(of: value.id), keeping: historyWindow)
            samples[value.id] = sample
        }
    }

    /// Text readings ("normal", "nominal") for badges.
    private var levels: [String: String] = [:]

    // MARK: - WidgetDataSource

    public func sample(for metric: String) -> MetricSample? { samples[metric] }

    public func state(for path: String) -> StateValue? {
        if let item = expected[path]?.item ?? states[path] {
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

    public func artwork(op: String, id: String) async -> Data? {
        let key = "\(op)|\(id)"
        if let cached = artworks.first(where: { $0.key == key }) { return cached.data }
        guard let session, availableOperations.contains(op) else { return nil }
        let epoch = self.epoch
        do {
            let answer = try await session.request(OperationID(rawValue: op), ArtworkRequest(id: id), as: Artwork.self)
            guard epoch == self.epoch else { return nil }
            guard answer.id == id, answer.jpeg.count <= Artwork.maxBytes else { return nil }
            artworks.removeAll { $0.key == key }
            artworks.append((key, answer.jpeg))
            if artworks.count > Self.artworkCacheSize { artworks.removeFirst(artworks.count - Self.artworkCacheSize) }
            Log.widgets.debug("Picture \(op, privacy: .public) \(id, privacy: .public) fetched (\(answer.jpeg.count, privacy: .public) bytes)")
            return answer.jpeg
        } catch {
            Log.widgets.info("Picture \(op, privacy: .public) \(id, privacy: .public) not fetched: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    public func perform(_ action: ActionRef, controlValue: ParamValue?, row: Row?) {
        guard session != nil, isAvailable(action.op) else {
            Log.widgets.info("Action \(action.op, privacy: .public) ignored: \(self.session == nil ? "not connected" : "not available on this Mac", privacy: .public)")
            return
        }
        if needsConfirmation.contains(action.op) {
            Log.widgets.info("Action \(action.op, privacy: .public) needs confirmation")
            let copy = Self.confirmationCopy(action, row, macName: macName)
            confirmationRequest = ConfirmationRequest(action: action, value: controlValue, row: row,
                                                      title: copy.title, body: copy.body, buttonTitle: copy.button)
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

    /// The confirmation sheet's words (design S13Confirm).
    static func confirmationCopy(_ action: ActionRef, _ row: Row?, macName: String?) -> (title: String, body: String, button: String) {
        let mac = macName.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "the Mac")
        switch action.op {
        case "processes.quit":
            let app = rowName(row)
            return (app.map { String(localized: "Quit “\($0)” on \(mac)?") } ?? String(localized: "Quit this app on \(mac)?"),
                    String(localized: "This happens on \(mac). Unsaved work in the app may be lost."),
                    app.map { String(localized: "Quit \($0)") } ?? String(localized: "Quit App"))
        default:
            return (String(localized: "Do this on \(mac)?"),
                    String(localized: "This happens on \(mac)."),
                    String(localized: "Continue"))
        }
    }

    static func confirmationTitle(_ action: ActionRef, _ row: Row?, macName: String? = nil) -> String {
        confirmationCopy(action, row, macName: macName).title
    }

    private static func rowName(_ row: Row?) -> String? {
        if case let .string(label)? = row?["label"], !label.isEmpty { label } else { nil }
    }

    // MARK: - Action states

    static func actionKey(_ operation: String, _ rowID: String?) -> String {
        operation + "|" + (rowID ?? "")
    }

    public func actionState(_ operation: String, rowID: String?) -> ActionState {
        actionStates[Self.actionKey(operation, rowID)] ?? .idle
    }

    private func setState(_ state: ActionState, _ op: String, _ row: Row?) {
        let key = Self.actionKey(op, row?.stableID)
        let generation = (actionGeneration[key] ?? 0) + 1
        actionGeneration[key] = generation
        actionStates[key] = state
        guard state == .done else { return }
        // The tick shows for 2 s, then the row shows its new state (S14Done).
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.actionGeneration[key] == generation else { return }
            self.actionStates[key] = nil
        }
    }

    /// The reason line for a failed action: "Couldn’t quit Xcode." and the
    /// Mac's explanation when it gave one (S14Fail).
    static func failureSentence(_ action: ActionRef, _ row: Row?, macMessage: String?, macName: String?) -> String {
        let name = rowName(row)
        let what: String = switch action.op {
        case "processes.quit": name.map { String(localized: "Couldn’t quit \($0).") } ?? String(localized: "Couldn’t quit the app.")
        case "apps.launch": name.map { String(localized: "Couldn’t open \($0).") } ?? String(localized: "Couldn’t open the app.")
        case "shortcuts.run", "automations.run": name.map { String(localized: "Couldn’t run “\($0)”.") } ?? String(localized: "Couldn’t run it.")
        case "developer.simulators.boot": name.map { String(localized: "Couldn’t boot \($0).") } ?? String(localized: "Couldn’t boot the simulator.")
        case "developer.simulators.shutdown": name.map { String(localized: "Couldn’t shut down \($0).") } ?? String(localized: "Couldn’t shut down the simulator.")
        case "audio.setOutput": name.map { String(localized: "Couldn’t switch to \($0).") } ?? String(localized: "Couldn’t switch the sound output.")
        default: String(localized: "That didn’t work.")
        }
        guard var reason = macMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty else {
            let mac = macName.flatMap { $0.isEmpty ? nil : $0 }
            return what + " " + (mac.map { String(localized: "\($0) didn’t answer.") } ?? String(localized: "The Mac didn’t answer."))
        }
        if let first = reason.first, first.isLowercase { reason = first.uppercased() + reason.dropFirst() }
        if let last = reason.last, !".!?…".contains(last) { reason += "." }
        return what + " " + reason
    }

    private func send(_ action: ActionRef, controlValue: ParamValue?, row: Row?, confirmed: Bool) {
        guard let session else { return }
        guard !pending.contains(action.op) else {
            Log.widgets.debug("Action \(action.op, privacy: .public) queued behind one in flight")
            if let replaced = queued[action.op], replaced.row?.stableID != row?.stableID {
                actionStates[Self.actionKey(action.op, replaced.row?.stableID)] = nil
            }
            queued[action.op] = (action, controlValue, row, confirmed)
            setState(.sending, action.op, row)
            return
        }
        pending.insert(action.op)
        let expectation = expect(action.expect)
        // A new action clears the last failure (S14Fail: "until the next action").
        for (key, state) in actionStates where state == .failed { actionStates[key] = nil }
        lastActionError = nil
        setState(.sending, action.op, row)
        var values = action.resolvedParams(controlValue: controlValue, row: row)
        if confirmed { values["confirmed"] = .bool(true) }
        let params = ActionParams(values)
        let op = action.op
        let epoch = self.epoch
        Log.widgets.info("Action \(op, privacy: .public) sent")
        Task {
            do throws(CompanionSession.RequestError) {
                try await session.call(OperationID(rawValue: action.op), params, idem: UUID())
                guard epoch == self.epoch else { return }
                Log.widgets.info("Action \(op, privacy: .public) succeeded")
                self.setState(.done, op, row)
            } catch {
                guard epoch == self.epoch else { return }
                Log.widgets.error("Action \(op, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                let message: String? = if case let .refused(wire) = error { wire.message } else { nil }
                self.lastActionError = Self.failureSentence(action, row, macMessage: message, macName: self.macName)
                self.setState(.failed, op, row)
                self.dropExpectation(expectation)
            }
            self.finished(action.op)
        }
    }

    /// Shows `values` until the Mac agrees, the action fails or 4 s pass.
    private func expect(_ values: [String: ParamValue]?) -> Int? {
        guard let values, !values.isEmpty else { return nil }
        expectations += 1
        let generation = expectations
        for (key, value) in values {
            let item: StateItem = switch value {
            case let .string(text): .text(text)
            case let .number(number): .number(number)
            case let .bool(flag): .bool(flag)
            }
            if states[key] != item { expected[key] = (item, generation) }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(ActionRef.expectationSeconds))
            self?.dropExpectation(generation)
        }
        return generation
    }

    private func dropExpectation(_ generation: Int?) {
        guard let generation else { return }
        let before = expected.count
        expected = expected.filter { $0.value.generation != generation }
        if expected.count != before { Log.widgets.debug("Expected state given up: showing the Mac's") }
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
        let now = Date()
        for step in 0..<40 {
            let value = 35 + 20 * sin(Double(step) / 4)
            apply(MetricsSnapshot(capturedAt: now.addingTimeInterval(Double(step - 39) * 2), values: [
                MetricValue(id: "cpu.total", value: .percent(value), source: "demo"),
                MetricValue(id: "memory.usedPercent", value: .percent(68), source: "demo"),
                MetricValue(id: "memory.used", value: .bytes(11 << 30), source: "demo"),
                MetricValue(id: "memory.pressure", value: .level("normal"), source: "demo"),
            ]))
        }
    }
}
