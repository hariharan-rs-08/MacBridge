import BridgeProtocol

/// Running Servers (2026-12-29, design V1–V16): dev servers on the Mac, with
/// Restart (when started from a terminal) and Stop. Level 8 for the details
/// sheet, the scope symbol, growing cards and two columns; older companions
/// draw `legacyList`.
public enum ServersWidgets {
    /// Stop and Restart name the process ("pid:start"); the row's `id` stays
    /// the same across a restart.
    static let stop = ActionRef(op: OperationID.serversStop.rawValue, params: ["id": .string("$item.ref")],
                                failureText: "Couldn’t stop {label}.")
    static let restart = ActionRef(op: OperationID.serversRestart.rawValue, params: ["id": .string("$item.ref")],
                                   failureText: "{label} didn’t start again.")

    static let restartButton = ButtonNode(label: "Restart", action: restart, style: .glass, role: .standard, progressLabel: "Restarting…")
    static let stopButton = ButtonNode(label: "Stop", action: stop, style: .glass, role: .destructive, progressLabel: "Stopping…")

    /// Restart (when the Mac can run it again), then Stop, always last.
    static let buttons: UINode = .stack(StackNode(axis: .horizontal, children: [
        .stack(StackNode(axis: .horizontal, children: [.button(restartButton)], whenItem: "canRestart")),
        .stack(StackNode(axis: .horizontal, children: [.button(stopButton)], whenItem: "canStop")),
    ], whenItem: "idle"))

    /// The kind's tile, the name with its scope symbol, ":5173 +1 · node ·
    /// 12 min", then the buttons, or "Restarting…" while it restarts (V15).
    static let row: UINode = .stack(StackNode(axis: .horizontal, children: [
        .symbol(SymbolNode(name: "apple.terminal", label: "Server", bind: .item("kindSymbol"), tile: true)),
        .value(ValueNode(bind: .item("label"), format: .number,
                         inline: InlineSymbol(bind: .item("scopeSymbol"), tone: .item("scopeTone"), trailing: true,
                                              spoken: .item("scopeSpoken")))),
        .badge(BadgeNode(bind: .item("detail"))),
        buttons,
        .stack(StackNode(axis: .horizontal, children: [.badge(BadgeNode(text: "Restarting…", busy: true))],
                         whenItem: "restarting")),
    ]))

    /// Ports, reach, program, where it started, when, CPU and memory; then
    /// Restart and Stop (V16Details). No command line (2026-12-29).
    static let details = RowDetails(groups: [
        DetailGroup(lines: [
            DetailLine(label: "Ports", field: "ports"),
            DetailLine(label: "Reachable from", field: "reach", noteField: "reachNote"),
        ]),
        DetailGroup(lines: [
            DetailLine(label: "Program", field: "program"),
            DetailLine(label: "Type", field: "type"),
            DetailLine(label: "Started from", field: "startedFrom"),
            DetailLine(label: "Started", field: "startedAgo"),
        ]),
        DetailGroup(lines: [
            DetailLine(label: "CPU", field: "cpu"),
            DetailLine(label: "Memory", field: "memory"),
        ]),
    ], actions: buttons, noteField: "note")

    static let allOption = WidgetOption.toggle("all", "Show all listening ports", default: false)

    /// `servers.all` when "Show all listening ports" is on (with "All ports"
    /// in the title row), else dev servers.
    static func list(limit: Int, growLimit: Int? = nil, columns: Int? = nil) -> UINode {
        func servers(_ collection: String, empty: String) -> UINode {
            .list(ListNode(label: "Running Servers", bind: .collection(collection), row: row, limit: limit, emptyText: empty,
                           showsAll: true, growLimit: growLimit, columns: columns, details: details, spokenField: "spoken",
                           footer: "Only servers started in Terminal can be restarted here.",
                           groupField: collection == "servers.all" ? "group" : nil))
        }
        return .stack(StackNode(axis: .vertical, children: [
            .stack(StackNode(axis: .vertical, children: [
                servers("servers.list", empty: "No dev servers running. Start one in Terminal and it appears here."),
            ], when: ConfigCondition(key: allOption.key, equals: .bool(false)))),
            .stack(StackNode(axis: .vertical, children: [
                .badge(BadgeNode(text: "All ports", inTitleRow: true)),
                servers("servers.all", empty: "Nothing is listening."),
            ], when: ConfigCondition(key: allOption.key, equals: .bool(true)))),
        ]))
    }

    /// Small (V3): "7 running", "Newest :8000"; "None running" when empty.
    static let small: UINode = .stack(StackNode(axis: .vertical, spacing: .small, children: [
        .stack(StackNode(axis: .vertical, spacing: .small, children: [
            .value(ValueNode(bind: .state("servers.countText"), format: .number, style: .title)),
            .value(ValueNode(bind: .state("servers.newest"), format: .number, style: .footnote)),
        ], whenState: ConfigCondition(key: "servers.any", equals: .bool(true)))),
        .stack(StackNode(axis: .vertical, spacing: .small, children: [
            .text(TextNode(text: "None running", style: .headline)),
            .text(TextNode(text: "Start one in Terminal.", style: .footnote)),
        ], whenState: ConfigCondition(key: "servers.none", equals: .bool(true)), centred: true)),
    ]))

    /// For companions before level 8: the level 3 rows, every size.
    static let legacyRow: UINode = .stack(StackNode(axis: .horizontal, children: [
        .symbol(SymbolNode(name: "network", label: "Server", tile: true)),
        .value(ValueNode(bind: .item("label"), format: .number)),
        .badge(BadgeNode(bind: .item("detail"))),
        .badge(BadgeNode(bind: .item("scope"))),
        buttons,
    ]))

    static let legacyList: UINode = .stack(StackNode(axis: .vertical, children: [
        .stack(StackNode(axis: .vertical, children: [
            .list(ListNode(label: "Running Servers", bind: .collection("servers.list"), row: legacyRow, limit: 4,
                           emptyText: "No dev servers running.", showsAll: true)),
        ], when: ConfigCondition(key: allOption.key, equals: .bool(false)))),
        .stack(StackNode(axis: .vertical, children: [
            .list(ListNode(label: "Listening Ports", bind: .collection("servers.all"), row: legacyRow, limit: 4,
                           emptyText: "Nothing is listening.", showsAll: true)),
        ], when: ConfigCondition(key: allOption.key, equals: .bool(true)))),
    ]))

    /// Medium: 3 rows (iPad 212 pt), growing to 4 on iPhone (V12). Large:
    /// 5 rows, up to 9 on iPhone, two columns on iPad.
    public static let running = WidgetDefinition(
        id: "servers.running", minRendererLevel: 8, title: "Running Servers",
        root: list(limit: 20), fallback: legacyList,
        summary: "Stop and restart dev servers running on the Mac", symbol: "server.rack", sizes: [.small, .medium, .large],
        layouts: [.small: small, .medium: list(limit: 3, growLimit: 4), .large: list(limit: 5, growLimit: 9, columns: 2)],
        options: [allOption])

    public static let all = [running]
}
