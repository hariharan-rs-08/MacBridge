import BridgeProtocol
import CompanionRenderer
import CompanionSession
import CompanionStore
import Foundation
import Observation

/// The dashboard's data (ADR-020), as the renderer and the app see it: the
/// catalog (`CatalogStore`), live values (`MetricStore`, `StateStore`),
/// actions (`ActionRunner`) and pictures (`ArtworkCache`). It keeps the
/// subscriptions in step with the widgets on the dashboard.
@MainActor
@Observable
public final class LiveWidgets: WidgetDataSource {
    let catalog = CatalogStore()
    private let metrics = MetricStore()
    private let states: StateStore
    private let actions: ActionRunner
    private let artworks = ArtworkCache()

    /// Agent time of the newest snapshot, and the offset to the agent clock.
    public private(set) var lastSnapshotAt: Date?
    private var clockOffset: TimeInterval = 0
    /// True once the newest values are older than `staleAfter`. A stored flag,
    /// so the dashboard is drawn again when it changes and not every second.
    public private(set) var valuesAreStale = false
    @ObservationIgnored private var staleWatch: Task<Void, Never>?

    private var session: (any WidgetSession)?
    /// Goes up on every `reset()`: an answer to a request made before it (for
    /// another Mac) is ignored.
    @ObservationIgnored private var epoch = 0
    @ObservationIgnored private var metricsTask: Task<Void, Never>?
    @ObservationIgnored private var stateTask: Task<Void, Never>?
    private var subscribed = CatalogStore.Needs()
    /// When each set of topics was last refreshed for a card coming on screen.
    @ObservationIgnored private var lastRefresh: [String: Date] = [:]

    /// The widgets on the selected dashboard: only what they read is
    /// subscribed to, with the options each one chose (`$config.<key>`,
    /// level 2). Nil until the dashboards are known: the whole catalog then.
    /// The controller sets it.
    public var placedWidgets: [DashboardWidget]? {
        didSet { if oldValue != placedWidgets, let session { subscribe(session) } }
    }

    public init() {
        let states = StateStore()
        self.states = states
        actions = ActionRunner(states: states)
    }

    // MARK: - Catalog

    public var report: CatalogReport? { catalog.report }
    public var problem: String? { catalog.problem }
    /// The widgets to show, in catalog order.
    public var widgets: [ValidatedWidget] { catalog.widgets }
    /// The validated widget for a dashboard entry, by catalog ID.
    public func widget(kind: String) -> ValidatedWidget? { widgets.first { $0.id == kind } }

    var cache: CompanionCache? {
        get { catalog.cache }
        set { catalog.cache = newValue }
    }

    func showCached(_ entry: CompanionCache.Entry?, for agentID: UUID) { catalog.showCached(entry, for: agentID) }

    // MARK: - Connection

    /// Loads the catalog and subscribes to what its widgets read. Called on
    /// every (re)connect; the catalog is sent again only if it changed.
    public func connected(to session: any WidgetSession, capabilities: [CapabilityDescriptor]) async {
        let first = self.session !== session
        self.session = session
        actions.connected(to: session, capabilities: capabilities)
        let epoch = self.epoch
        let offset = await session.agentClockOffset ?? 0
        guard epoch == self.epoch else { return }
        clockOffset = offset
        do throws(CompanionSession.RequestError) {
            let answer = try await session.request(.uiCatalog, catalog.request, as: UICatalog.self)
            guard epoch == self.epoch else { return }
            catalog.received(answer, operations: actions.operations)
        } catch {
            guard epoch == self.epoch else { return }
            catalog.failed(error)
        }
        subscribe(session, again: first)
    }

    /// Forget everything (another Mac, or forgotten): nothing of one Mac,
    /// shown or waiting to be sent, may reach the next one.
    public func reset() {
        Log.widgets.debug("Widgets reset")
        epoch += 1
        session = nil
        metricsTask?.cancel()
        metricsTask = nil
        stateTask?.cancel()
        stateTask = nil
        subscribed = CatalogStore.Needs()
        lastRefresh = [:]
        staleWatch?.cancel()
        staleWatch = nil
        valuesAreStale = false
        lastSnapshotAt = nil
        clockOffset = 0
        catalog.reset()
        metrics.removeAll()
        states.removeAll()
        actions.reset()
        artworks.removeAll()
    }

    /// Seconds since the newest values, by the agent's clock (docs 4.11).
    public func secondsSinceUpdate(now: Date = Date()) -> TimeInterval? {
        lastSnapshotAt.map { now.addingTimeInterval(clockOffset).timeIntervalSince($0) }
    }

    /// Values older than 3 intervals of the fastest group shown are stale
    /// (6 s with CPU on the dashboard, 90 s with only Battery).
    public func isStale(now: Date = Date()) -> Bool {
        guard let age = secondsSinceUpdate(now: now) else { return false }
        return age > staleAfter
    }

    private var staleAfter: TimeInterval { 3 * (subscribed.groups.map(SamplingProfile.balanced.interval(for:)).min() ?? 2) }

    /// New values came: they are live, and one task waits for the moment they
    /// no longer are.
    private func watchStaleness() {
        if valuesAreStale { valuesAreStale = false }
        guard staleWatch == nil else { return }
        staleWatch = Task { [weak self] in
            while let left = self?.secondsUntilStale {
                if left <= 0 {
                    self?.valuesAreStale = true
                    break
                }
                try? await Task.sleep(for: .seconds(left + 0.1))
                if Task.isCancelled { return }
            }
            self?.staleWatch = nil
        }
    }

    private var secondsUntilStale: TimeInterval? { secondsSinceUpdate().map { staleAfter - $0 } }

    // MARK: - Subscriptions

    /// Subscribes to what the placed widgets read now; `again` also when that
    /// didn't change (a new session).
    private func subscribe(_ session: any WidgetSession, again: Bool = false) {
        let needs = catalog.needs(of: placedWidgets)
        let before = subscribed
        subscribed = needs
        if again || metricsTask == nil || needs.groups != before.groups { subscribeMetrics(session, needs.groups) }
        if again || stateTask == nil || needs.topics != before.topics { subscribeState(session, needs.topics) }
    }

    private func subscribeMetrics(_ session: any WidgetSession, _ groups: Set<MetricGroup>) {
        metricsTask?.cancel()
        metricsTask = nil
        let groupList = groups.map(\.rawValue).sorted().joined(separator: ", ")
        Log.widgets.info("Metrics subscription: [\(groupList, privacy: .public)]")
        guard !groups.isEmpty else {
            valuesAreStale = false
            lastSnapshotAt = nil        // no metric on the dashboard: no "Updated … ago"
            return
        }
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

    private func subscribeState(_ session: any WidgetSession, _ topics: Set<String>) {
        stateTask?.cancel()
        stateTask = nil
        let topicList = topics.sorted().joined(separator: ", ")
        Log.widgets.info("State subscription: [\(topicList, privacy: .public)]")
        guard !topics.isEmpty else { return }
        stateTask = Task { [weak self] in
            let stream = await session.subscribe(.stateSubscribe, StateSubscription(topics: topics.sorted()))
            for await message in stream {
                guard !Task.isCancelled else { return }
                guard let snapshot = message.body(as: StateSnapshot.self) else { continue }
                self?.applyState(snapshot)
            }
        }
    }

    func apply(_ snapshot: MetricsSnapshot) {
        lastSnapshotAt = snapshot.capturedAt
        metrics.apply(snapshot, keeping: catalog.historyWindow)
        watchStaleness()
    }

    func applyState(_ snapshot: StateSnapshot) { states.replace(with: snapshot.values) }

    /// A card came on screen: one `state.snapshot` request for its topics,
    /// merged into the current state. At most once per 2 s per set of
    /// topics, so scrolling past a card doesn't ask again and again.
    /// (Never `state.subscribe`: the Mac opens a stream for every one of
    /// those, and they used up the session's 16 subscriptions.)
    public func refreshState(for node: UINode) {
        let topics = Set(node.allBindings.compactMap(\.stateTopic)).intersection(subscribed.topics)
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
                self?.states.merge(snapshot.values)
            } catch {
                Log.widgets.info("State refresh failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: - Values

    public func sample(for metric: String) -> MetricSample? { metrics.sample(metric) }

    public func state(for path: String) -> StateValue? {
        switch states[path] {
        case let .number(value): .number(value)
        case let .bool(value): .bool(value)
        case let .text(value): .text(value)
        case let .rows(rows): .rows(rows.map(Row.init))
        case nil: metrics.level(path).map(StateValue.text)
        }
    }

    public func collection(for id: String) -> [Row] {
        if case let .rows(rows)? = states[id] { rows.map(Row.init) } else { [] }
    }

    public func artwork(op: String, id: String) async -> Data? {
        if let cached = artworks.picture(op: op, id: id) { return cached }
        guard let session, isAvailable(op) else { return nil }
        let epoch = self.epoch
        do {
            let answer = try await session.request(OperationID(rawValue: op), ArtworkRequest(id: id), as: Artwork.self)
            guard epoch == self.epoch else { return nil }
            guard answer.id == id, answer.jpeg.count <= Artwork.maxBytes else { return nil }
            artworks.store(answer.jpeg, op: op, id: id)
            Log.widgets.debug("Picture \(op, privacy: .public) \(id, privacy: .public) fetched (\(answer.jpeg.count, privacy: .public) bytes)")
            return answer.jpeg
        } catch {
            Log.widgets.info("Picture \(op, privacy: .public) \(id, privacy: .public) not fetched: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    // MARK: - Actions

    public typealias ConfirmationRequest = ActionConfirmation
    public var confirmationRequest: ActionConfirmation? { actions.confirmation }
    /// Why the last action failed; until the next one (S14Fail).
    public var lastActionError: String? { actions.lastError }
    /// The Mac's name for confirmation copy ("Quit “Xcode” on Studio Mac?");
    /// the controller sets it. Nil reads as "the Mac".
    public var macName: String? {
        get { actions.macName }
        set { actions.macName = newValue }
    }

    public func isAvailable(_ operation: String) -> Bool { actions.isAvailable(operation) }
    public func isPending(_ operation: String) -> Bool { actions.isPending(operation) }
    public func actionState(_ operation: String, rowID: String?) -> ActionState { actions.actionState(operation, rowID: rowID) }
    public func perform(_ action: ActionRef, controlValue: ParamValue?, row: Row?) {
        actions.perform(action, controlValue: controlValue, row: row)
    }
    public func confirm() { actions.confirm() }
    public func cancelConfirmation() { actions.cancelConfirmation() }
}
