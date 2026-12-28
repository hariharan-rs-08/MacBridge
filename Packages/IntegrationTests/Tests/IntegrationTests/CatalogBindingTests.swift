import AgentAutomation
import AgentCapabilities
import AgentMonitoring
import AgentRuntime
import BridgeProtocol
import Foundation
import Testing

/// Every binding of every widget the Mac app ships reaches a metric group or
/// a state topic somebody provides: a widget is never empty because nothing
/// was subscribed for it.
@Suite("Catalog bindings are subscribable")
struct CatalogBindingTests {
    static let widgets = MonitoringWidgets.all + ControlWidgets.all + DeveloperWidgets.all + ClaudeWidgets.all
        + AntigravityWidgets.all + [AutomationWidgets.macros]

    static var topics: Set<String> {
        let engine = AutomationEngine(storage: InMemoryAutomationStorage(), hooks: AutomationEngine.Hooks(grants: { _ in nil }))
        let providers: [any StateProvider] = [
            ControlsHandler(controls: FakeSystemControls(), settings: { ControlSettings() }), DeveloperHandler(settings: { DeveloperSettings() }),
            DiskVolumeState(volumes: { [] }, watchMounts: false), ClaudeUsageState(), AntigravityUsageState(), MacroState(engine: engine),
        ]
        return Set(providers.flatMap(\.topics.keys))
    }

    @Test(arguments: widgets)
    func everyBindingHasASource(_ widget: WidgetDefinition) {
        let topics = Self.topics
        let trees = [widget.root] + [widget.fallback].compactMap(\.self) + (widget.layouts ?? [:]).values
        for binding in trees.reduce(into: Set<DataBinding>(), { $0.formUnion($1.allBindings) }) {
            switch binding {
            case .metric: #expect(binding.metricGroup != nil, "\(widget.id): \(binding.id)")
            case .state, .collection: #expect(binding.stateTopic.map(topics.contains) == true, "\(widget.id): \(binding.id)")
            case .item: break
            }
        }
    }

    /// Buttons that show their progress say what they do in the definition
    /// (level 7): the iPhone needs no table of operations and labels.
    @Test(arguments: widgets)
    func buttonsCarryTheirMeaning(_ widget: WidgetDefinition) {
        func check(_ node: UINode, inRow: Bool) {
            if case let .button(button) = node, inRow || button.iconOnly != true {
                #expect(button.role != nil && button.progressLabel != nil && button.action.failureText != nil, "\(widget.id): \(button.label)")
            }
            let list = if case .list = node { true } else { false }
            for child in node.children { check(child, inRow: inRow || list) }
        }
        for tree in [widget.root] + [widget.fallback].compactMap(\.self) + (widget.layouts ?? [:]).values { check(tree, inRow: false) }
    }
}
