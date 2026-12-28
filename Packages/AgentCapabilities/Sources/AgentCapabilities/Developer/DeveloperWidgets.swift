import BridgeProtocol

/// The developer dashboard's widgets (FR-08; design boards WBuilds, WTests,
/// WSims, WRepos: one size each, medium).
public enum DeveloperWidgets {
    static let resultLevels = [Threshold(atLeast: 1, level: .critical)]

    /// The newest run's counts, then its failing tests. `developer.failures`
    /// rows carry `project`, `name` and `message`: the iPhone opens a
    /// failing test (or "All") to show its message (S06Developer).
    public static let results = WidgetDefinition(
        id: "developer.results", title: "Test Results",
        root: .stack(StackNode(axis: .vertical, spacing: .small, children: [
            .list(ListNode(bind: .collection("developer.results"), row: .stack(StackNode(axis: .horizontal, children: [
                .value(ValueNode(bind: .item("label"), format: .number)),
                .badge(BadgeNode(bind: .item("result"))),
                .value(ValueNode(label: "Passed", bind: .item("passed"), format: .number)),
                .value(ValueNode(label: "Failed", bind: .item("failed"), format: .number, thresholds: resultLevels)),
            ])), limit: 1, emptyText: "No test results yet. Run tests in Xcode.")),
            .list(ListNode(label: "Failed Tests", bind: .collection("developer.failures"), row: .stack(StackNode(axis: .horizontal, children: [
                .value(ValueNode(bind: .item("name"), format: .number)),
                .badge(BadgeNode(bind: .item("project"))),
            ])), limit: 2, emptyText: "", showsAll: true)),
        ])),
        summary: "Passed and failed tests of the newest run", symbol: "checkmark.diamond", sizes: [.medium])

    public static let simulators = WidgetDefinition(
        id: "developer.simulators", title: "Simulators",
        root: .list(ListNode(bind: .collection("developer.simulators"), row: .stack(StackNode(axis: .horizontal, children: [
            .value(ValueNode(bind: .item("label"), format: .number)),
            .badge(BadgeNode(bind: .item("state"))),
            .button(ButtonNode(label: "Boot", symbol: "power", iconOnly: true, action: boot, role: .standard, progressLabel: "Booting…")),
            .button(ButtonNode(label: "Shut Down", symbol: "stop.circle", iconOnly: true, action: shutDown,
                               role: .destructive, progressLabel: "Shutting down…")),
        ])), limit: 12, emptyText: "No simulators.")),
        summary: "Boot and shut down simulators", symbol: "iphone", sizes: [.medium, .large],
        layouts: [.medium: simulatorList(limit: 3), .large: simulatorList(limit: 8)])

    static let boot = ActionRef(op: "developer.simulators.boot", params: ["udid": .string("$item.id")], failureText: "Couldn’t boot {label}.")
    static let shutDown = ActionRef(op: "developer.simulators.shutdown", params: ["udid": .string("$item.id")], failureText: "Couldn’t shut down {label}.")

    /// Medium shows 3 simulators and Large 8; "All N" opens the rest.
    /// One glass capsule per row: Start while shut down, Stop while running.
    static func simulatorList(limit: Int) -> UINode {
        .list(ListNode(label: "Simulators", bind: .collection("developer.simulators"),
                       row: .stack(StackNode(axis: .horizontal, children: [
            .value(ValueNode(bind: .item("name"), format: .number)),
            .badge(BadgeNode(bind: .item("state"))),
            .stack(StackNode(axis: .horizontal, children: [
                .button(ButtonNode(label: "Start", action: boot, style: .glass, role: .standard, progressLabel: "Starting…")),
            ], whenItem: "canStart")),
            .stack(StackNode(axis: .horizontal, children: [
                .button(ButtonNode(label: "Stop", action: shutDown, style: .glass, role: .destructive, progressLabel: "Stopping…")),
            ], whenItem: "canStop")),
        ])), limit: limit, emptyText: "No simulators.", showsAll: true))
    }

    public static let repositories = WidgetDefinition(
        id: "developer.repos", title: "Repositories",
        root: .list(ListNode(bind: .collection("developer.repos"), row: .stack(StackNode(axis: .horizontal, children: [
            .value(ValueNode(bind: .item("label"), format: .number)),
            .badge(BadgeNode(bind: .item("branch"))),
            .badge(BadgeNode(bind: .item("status"))),
            .value(ValueNode(label: "Ahead", bind: .item("ahead"), format: .number)),
            .value(ValueNode(label: "Behind", bind: .item("behind"), format: .number)),
        ])), limit: 10, emptyText: "Choose repositories in MacBridge Settings on the Mac.")),
        summary: "Branch and changes of your repositories", symbol: "arrow.triangle.branch", sizes: [.medium])

    public static let tasks = WidgetDefinition(
        id: "developer.tasks", title: "Builds Running",
        root: .list(ListNode(bind: .collection("developer.tasks"), row: .stack(StackNode(axis: .horizontal, children: [
            .value(ValueNode(bind: .item("label"), format: .number)),
            .value(ValueNode(bind: .item("elapsed"), format: .duration)),
        ])), limit: 10, emptyText: "Nothing is building.")),
        summary: "Builds and tests running now", symbol: "hammer", sizes: [.medium])

    public static let all = [results, simulators, repositories, tasks]
}
