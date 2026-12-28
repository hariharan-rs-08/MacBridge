import BridgeProtocol
import CompanionRenderer
import CompanionStore
import Foundation
import Observation

/// The agent's widget catalog, checked for this renderer (ADR-020), and what
/// the placed widgets read from the Mac.
@MainActor
@Observable
final class CatalogStore {
    private(set) var report: CatalogReport? {
        didSet { historyWindow = Self.longestChart(in: report) }
    }
    private(set) var problem: String?
    private var cachedVersion: Int?
    private var agentID: UUID?
    /// Keeps the catalog so widgets draw before the connection (docs 4.14).
    @ObservationIgnored var cache: CompanionCache?

    /// The widgets to show, in catalog order.
    var widgets: [ValidatedWidget] { report?.widgets ?? [] }

    /// Draws the cached catalog for a Mac until the live one arrives.
    func showCached(_ entry: CompanionCache.Entry?, for agentID: UUID) {
        self.agentID = agentID
        guard report == nil, let entry, let definition = entry.catalogDefinition else { return }
        show(definition: definition)
        cachedVersion = entry.catalogVersion
        Log.widgets.info("Showing the cached catalog (version \(entry.catalogVersion ?? -1, privacy: .public), \(self.widgets.count, privacy: .public) widgets)")
    }

    /// Checks and shows a definition as it is, for the cache and the demo.
    func show(definition: String) {
        report = CatalogLoader.load(Data(definition.utf8), rendererLevel: CompanionRendererModule.rendererLevel)
    }

    /// What to ask the Mac: it answers with a definition only if it changed.
    var request: UICatalogRequest {
        UICatalogRequest(rendererLevel: CompanionRendererModule.rendererLevel, cachedVersion: cachedVersion)
    }

    func received(_ answer: UICatalog, operations: Set<String>) {
        guard let definition = answer.definition else {
            Log.widgets.info("Catalog unchanged (cached version still current)")
            return
        }
        let report = CatalogLoader.load(Data(definition.utf8), rendererLevel: CompanionRendererModule.rendererLevel,
                                        availableOperations: operations)
        self.report = report
        problem = report.catalogError
        if let error = report.catalogError {
            cachedVersion = nil
            Log.widgets.error("Catalog version \(answer.catalogVersion, privacy: .public) rejected: \(error, privacy: .public)")
            return
        }
        cachedVersion = answer.catalogVersion
        Log.widgets.info("Catalog version \(answer.catalogVersion, privacy: .public) loaded: \(report.widgets.count, privacy: .public) widgets")
        if let agentID {
            cache?.update(agentID) { $0.catalogVersion = answer.catalogVersion; $0.catalogDefinition = definition }
        }
    }

    func failed(_ error: any Error) {
        Log.widgets.error("Couldn't load the catalog: \(String(describing: error), privacy: .public)")
        problem = String(localized: "Couldn’t load widgets from the Mac.", bundle: .module)
    }

    func reset() {
        agentID = nil
        report = nil
        problem = nil
        cachedVersion = nil
    }

    // MARK: - What the widgets read

    /// The data the placed widgets read; nil `placed` (the dashboards aren't
    /// known yet) means every widget of the catalog.
    struct Needs: Equatable {
        var groups: Set<MetricGroup> = []
        var topics: Set<String> = []
    }

    func needs(of placed: [DashboardWidget]?) -> Needs {
        var needs = Needs()
        for widget in widgets {
            let configurations = Self.configurations(of: widget, in: placed)
            guard !configurations.isEmpty else { continue }
            let bindings = Self.trees(of: widget, configurations).reduce(into: Set<DataBinding>()) { $0.formUnion($1.allBindings) }
            needs.groups.formUnion(bindings.compactMap(\.metricGroup))
            needs.topics.formUnion(bindings.compactMap(\.stateTopic))
            // The choices of its options ("disk.volumes").
            needs.topics.formUnion(widget.options.compactMap { $0.choicesFrom?.stateTopic })
        }
        return needs
    }

    /// The options of each placed copy of a widget; none when it isn't placed.
    private static func configurations(of widget: ValidatedWidget, in placed: [DashboardWidget]?) -> [[String: ParamValue]] {
        guard let placed else { return [widget.resolvedConfiguration([:])] }
        return placed.filter { $0.kind == widget.id }.reduce(into: []) { found, placed in
            let resolved = widget.resolvedConfiguration(placed.configuration)
            if !found.contains(resolved) { found.append(resolved) }
        }
    }

    /// Every tree a widget may draw: its root or fallback and its layout for
    /// each size, with the options applied, so `$config.` bindings name what
    /// is really read.
    private static func trees(of widget: ValidatedWidget, _ configurations: [[String: ParamValue]]) -> [UINode] {
        let trees: [UINode] = switch widget.status {
        case let .ready(node): [node] + WidgetSize.allCases.compactMap { widget.layouts[$0] }
        case let .fallback(node): [node]
        case .needsUpdate, .rejected: []
        }
        guard !widget.options.isEmpty else { return trees }
        return configurations.flatMap { configuration in trees.map { $0.applyingConfig(configuration) } }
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
}
