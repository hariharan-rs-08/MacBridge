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
        + AntigravityWidgets.all + ServersWidgets.all + BluetoothWidgets.all + MacLockWidgets.all + [AutomationWidgets.macros]

    static let noBluetooth = BluetoothHandler.Sources(
        availability: { .off }, devices: { [] }, kind: { _ in nil }, connect: { _ throws(BluetoothDevices.Failure) in },
        disconnect: { _ throws(BluetoothDevices.Failure) in }, watch: { _ in })

    static var topics: Set<String> {
        let engine = AutomationEngine(storage: InMemoryAutomationStorage(), hooks: AutomationEngine.Hooks(grants: { _ in nil }))
        let providers: [any StateProvider] = [
            ControlsHandler(controls: FakeSystemControls(), settings: { ControlSettings() }), DeveloperHandler(settings: { DeveloperSettings() }),
            DiskVolumeState(volumes: { [] }, watchMounts: false), ClaudeUsageState(), AntigravityUsageState(), MacroState(engine: engine),
            ServersHandler(scan: { [] }), BluetoothHandler(sources: noBluetooth), MacLockHandler(),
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

/// Package strings are looked up in the package, not in the app: a string
/// without `bundle: .module`, or one missing from its catalog, would never
/// be translated.
@Suite("Package strings are in their catalogs")
struct PackageStringTests {
    @Test(arguments: ["BridgeDesign", "CompanionRenderer", "CompanionHost", "AgentHost"])
    func everyStringIsInTheCatalog(_ package: String) throws {
        struct Catalog: Decodable { struct Entry: Decodable {}; let strings: [String: Entry] }
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()        // Packages/IntegrationTests/Tests/IntegrationTests
            .appendingPathComponent("../../../\(package)/Sources/\(package)").standardizedFileURL
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: folder.appendingPathComponent("Resources/Localizable.xcstrings")))
        #expect(!catalog.strings.isEmpty)
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            for line in source.split(separator: "\n") where line.contains("String(localized:") {
                #expect(line.contains("bundle: .module"), "\(file.lastPathComponent): \(line)")
            }
            // Strings without values; those with some are checked by their build.
            for match in source.matches(of: #/localized: "([^"\\]+)", bundle: \.module/#) {
                #expect(catalog.strings[String(match.1)] != nil, "\(file.lastPathComponent): \(match.1)")
            }
        }
    }
}
