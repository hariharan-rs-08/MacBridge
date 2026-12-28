import BridgeProtocol

/// Running Servers (2026-12-29): dev servers on the Mac, with Restart (when
/// started from a terminal) and Stop. Existing primitives only.
public enum ServersWidgets {
    static let stop = ActionRef(op: OperationID.serversStop.rawValue, params: ["id": .string("$item.id")],
                                failureText: "Couldn’t stop {label}.")
    static let restart = ActionRef(op: OperationID.serversRestart.rawValue, params: ["id": .string("$item.id")],
                                   failureText: "Couldn’t restart {label}.")

    /// Network symbol, folder name, "node · :5173 · 2 h" and "Network", then
    /// Restart (when the Mac can run it again) and Stop.
    static let row: UINode = .stack(StackNode(axis: .horizontal, children: [
        .symbol(SymbolNode(name: "network", label: "Server", tile: true)),
        .value(ValueNode(bind: .item("label"), format: .number)),
        .badge(BadgeNode(bind: .item("detail"))),
        .badge(BadgeNode(bind: .item("scope"))),
        .stack(StackNode(axis: .horizontal, children: [
            .button(ButtonNode(label: "Restart", action: restart, style: .glass, role: .standard, progressLabel: "Restarting…")),
        ], whenItem: "canRestart")),
        .button(ButtonNode(label: "Stop", action: stop, style: .glass, role: .destructive, progressLabel: "Stopping…")),
    ]))

    static let allOption = WidgetOption.toggle("all", "Show all listening ports", default: false)

    /// `servers.all` when "Show all listening ports" is on, else dev servers.
    static func list(limit: Int, showsAll: Bool) -> UINode {
        .stack(StackNode(axis: .vertical, children: [
            .stack(StackNode(axis: .vertical, children: [
                .list(ListNode(label: "Running Servers", bind: .collection("servers.list"), row: row, limit: limit,
                               emptyText: "No dev servers running.", showsAll: showsAll)),
            ], when: ConfigCondition(key: allOption.key, equals: .bool(false)))),
            .stack(StackNode(axis: .vertical, children: [
                .list(ListNode(label: "Listening Ports", bind: .collection("servers.all"), row: row, limit: limit,
                               emptyText: "Nothing is listening.", showsAll: showsAll)),
            ], when: ConfigCondition(key: allOption.key, equals: .bool(true)))),
        ]))
    }

    public static let running = WidgetDefinition(
        id: "servers.running", minRendererLevel: 3, title: "Running Servers",
        root: list(limit: 20, showsAll: false),
        summary: "Stop and restart dev servers running on the Mac", symbol: "server.rack", sizes: [.medium, .large],
        layouts: [.medium: list(limit: 4, showsAll: true), .large: list(limit: 9, showsAll: true)], options: [allOption])

    public static let all = [running]
}
