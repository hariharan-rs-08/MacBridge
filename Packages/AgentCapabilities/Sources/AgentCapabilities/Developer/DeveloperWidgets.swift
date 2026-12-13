import BridgeProtocol

/// The developer dashboard's widgets (FR-08).
public enum DeveloperWidgets {
    static let resultLevels = [Threshold(atLeast: 1, level: .critical)]

    public static let results = WidgetDefinition(
        id: "developer.results", title: "Test results",
        root: .list(ListNode(bind: .collection("developer.results"), row: .stack(StackNode(axis: .horizontal, children: [
            .value(ValueNode(bind: .item("label"), format: .number)),
            .badge(BadgeNode(bind: .item("result"))),
            .value(ValueNode(label: "Failed", bind: .item("failed"), format: .number, thresholds: resultLevels)),
        ])), limit: 5, emptyText: "No test results yet. Run tests in Xcode.")))

    public static let simulators = WidgetDefinition(
        id: "developer.simulators", title: "Simulators",
        root: .list(ListNode(bind: .collection("developer.simulators"), row: .stack(StackNode(axis: .horizontal, children: [
            .value(ValueNode(bind: .item("label"), format: .number)),
            .badge(BadgeNode(bind: .item("state"))),
            .button(ButtonNode(label: "Boot", symbol: "power", iconOnly: true,
                               action: ActionRef(op: "developer.simulators.boot", params: ["udid": .string("$item.id")]))),
            .button(ButtonNode(label: "Shut down", symbol: "stop.circle", iconOnly: true,
                               action: ActionRef(op: "developer.simulators.shutdown", params: ["udid": .string("$item.id")]))),
        ])), limit: 12, emptyText: "No simulators.")))

    public static let repositories = WidgetDefinition(
        id: "developer.repos", title: "Repositories",
        root: .list(ListNode(bind: .collection("developer.repos"), row: .stack(StackNode(axis: .vertical, spacing: .small, children: [
            .stack(StackNode(axis: .horizontal, children: [
                .value(ValueNode(bind: .item("label"), format: .number)),
                .badge(BadgeNode(bind: .item("branch"))),
            ])),
            .value(ValueNode(label: "Status", bind: .item("status"), format: .number)),
        ])), limit: 10, emptyText: "Choose repositories in MacBridge Settings on the Mac.")))

    public static let tasks = WidgetDefinition(
        id: "developer.tasks", title: "Builds running",
        root: .list(ListNode(bind: .collection("developer.tasks"), row: .stack(StackNode(axis: .horizontal, children: [
            .value(ValueNode(bind: .item("label"), format: .number)),
            .value(ValueNode(bind: .item("elapsed"), format: .duration)),
        ])), limit: 10, emptyText: "Nothing is building.")))

    public static let all = [results, simulators, repositories, tasks]
}
