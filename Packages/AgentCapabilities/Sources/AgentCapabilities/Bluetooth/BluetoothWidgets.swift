import BridgeProtocol

/// Bluetooth (2026-12-29): the Mac's paired devices, connected first, with
/// Connect / Disconnect. Disconnecting a keyboard, mouse or trackpad asks
/// first (`bluetooth.disconnectInput`). Existing primitives (level 3).
public enum BluetoothWidgets {
    static func ref(_ op: OperationID, failure: String) -> ActionRef {
        ActionRef(op: op.rawValue, params: ["address": .string("$item.id")], failureText: failure)
    }

    static let connect = ref(.bluetoothConnect, failure: "Couldn’t connect {label}.")
    static let disconnect = ref(.bluetoothDisconnect, failure: "Couldn’t disconnect {label}.")
    static let disconnectInput = ref(.bluetoothDisconnectInput, failure: "Couldn’t disconnect {label}.")

    static func only(_ field: String, _ button: ButtonNode) -> UINode {
        .stack(StackNode(axis: .horizontal, children: [.button(button)], whenItem: field))
    }

    /// The device's symbol, name and "Connected · 80%", then one button.
    static func row(buttons: Bool) -> UINode {
        .stack(StackNode(axis: .horizontal, children: [
            .symbol(SymbolNode(name: "dot.radiowaves.left.and.right", label: "Device", bind: .item("symbol"), tile: true)),
            .value(ValueNode(bind: .item("label"), format: .number)),
            .badge(BadgeNode(bind: .item("status"))),
        ] + (buttons ? [
            only("notConnected", ButtonNode(label: "Connect", action: connect, style: .glass, role: .standard, progressLabel: "Connecting…")),
            only("output", ButtonNode(label: "Disconnect", action: disconnect, style: .glass, role: .standard, progressLabel: "Disconnecting…")),
            only("input", ButtonNode(label: "Disconnect", action: disconnectInput, style: .glass, role: .destructive,
                                     progressLabel: "Disconnecting…")),
        ] : [])))
    }

    static func when(_ status: String, _ children: [UINode]) -> UINode {
        .stack(StackNode(axis: .vertical, spacing: .small, children: children,
                         whenState: ConfigCondition(key: "bluetooth.status", equals: .string(status))))
    }

    /// Bluetooth off, or MacBridge not allowed to use it.
    static let problems: [UINode] = [
        when("off", [.text(TextNode(text: "Bluetooth is off", style: .headline)),
                     .value(ValueNode(bind: .state("bluetooth.message"), format: .number, style: .footnote))]),
        when("denied", [.text(TextNode(text: "Bluetooth not allowed", style: .headline)),
                        .value(ValueNode(bind: .state("bluetooth.message"), format: .number, style: .footnote))]),
    ]

    static func card(_ list: UINode) -> UINode {
        .stack(StackNode(axis: .vertical, spacing: .small, children: [when("ready", [list])] + problems))
    }

    /// Small: connected devices only, no buttons. Medium 4, Large 9, with "All N".
    static let small = card(.list(ListNode(label: "Connected", bind: .collection("bluetooth.connected"), row: row(buttons: false),
                                           limit: 2, emptyText: "Nothing connected.")))
    static func devices(limit: Int, showsAll: Bool) -> UINode {
        card(.list(ListNode(label: "Bluetooth Devices", bind: .collection("bluetooth.devices"), row: row(buttons: true),
                            limit: limit, emptyText: "No paired devices.", showsAll: showsAll)))
    }

    public static let devices = WidgetDefinition(
        id: "bluetooth.devices", minRendererLevel: 3, title: "Bluetooth",
        root: devices(limit: 20, showsAll: false),
        summary: "Connect and disconnect the Mac’s Bluetooth devices", symbol: "wave.3.right", sizes: [.small, .medium, .large],
        layouts: [.small: small, .medium: devices(limit: 4, showsAll: true), .large: devices(limit: 9, showsAll: true)])

    public static let all = [devices]
}
