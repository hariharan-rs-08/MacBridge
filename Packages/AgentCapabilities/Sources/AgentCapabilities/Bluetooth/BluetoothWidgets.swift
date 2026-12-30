import BridgeProtocol

/// Bluetooth (2026-12-29, design X1–X13): the Mac's paired devices, connected
/// first, with Connect / Disconnect. Disconnecting a keyboard, mouse or
/// trackpad asks first (`bluetooth.disconnectInput`). Level 8 for the name's
/// colour, the battery symbol, the red "Low", growing cards and two
/// columns; older companions draw `legacy`.
public enum BluetoothWidgets {
    static func ref(_ op: OperationID, failure: String) -> ActionRef {
        ActionRef(op: op.rawValue, params: ["address": .string("$item.id")], failureText: failure)
    }

    static let connect = ref(.bluetoothConnect, failure: "Couldn’t connect. Make sure the device is on and nearby.")
    static let disconnect = ref(.bluetoothDisconnect, failure: "Couldn’t disconnect. Try again, or do it on the Mac.")
    static let disconnectInput = ref(.bluetoothDisconnectInput, failure: "Couldn’t disconnect. Try again, or do it on the Mac.")

    static func only(_ field: String, _ button: ButtonNode) -> UINode {
        .stack(StackNode(axis: .horizontal, children: [.button(button)], whenItem: field))
    }

    /// Connect, or Disconnect (red for keyboards, mice and trackpads).
    static let buttons: [UINode] = [
        only("notConnected", ButtonNode(label: "Connect", action: connect, style: .glass, role: .standard, progressLabel: "Connecting…")),
        only("output", ButtonNode(label: "Disconnect", action: disconnect, style: .glass, role: .standard, progressLabel: "Disconnecting…")),
        only("input", ButtonNode(label: "Disconnect", action: disconnectInput, style: .glass, role: .destructive,
                                 progressLabel: "Disconnecting…")),
    ]

    /// The kind's tile, the name (secondary while not connected), the
    /// battery with its symbol and a red "Low", then one button (X12).
    static func row(buttons withButtons: Bool) -> UINode {
        .stack(StackNode(axis: .horizontal, children: [
            .symbol(SymbolNode(name: "wave.3.right", label: "Device", bind: .item("symbol"), tile: true)),
            .value(ValueNode(bind: .item("label"), format: .number, tone: .item("nameTone"))),
            .badge(BadgeNode(bind: .item("battery"),
                             inline: InlineSymbol(bind: .item("batterySymbol"), text: .item("batteryLow"), tone: .item("batteryTone")))),
        ] + (withButtons ? buttons : [])))
    }

    static func when(_ key: String, _ value: ParamValue, centred: Bool = false, _ children: [UINode]) -> UINode {
        .stack(StackNode(axis: .vertical, spacing: .small, children: children,
                         whenState: ConfigCondition(key: key, equals: value), centred: centred ? true : nil))
    }

    /// A headline and a line under it, centred in the card (X10).
    static func message(_ key: String, _ value: ParamValue, _ title: String, _ detail: UINode) -> UINode {
        when(key, value, centred: true, [.text(TextNode(text: title, style: .headline)), detail])
    }

    static func message(_ key: String, _ value: ParamValue, _ title: String, _ detail: String) -> UINode {
        message(key, value, title, .text(TextNode(text: detail, style: .footnote)))
    }

    static func devices(limit: Int, growLimit: Int? = nil, columns: Int? = nil) -> UINode {
        .stack(StackNode(axis: .vertical, spacing: .small, children: [
            when("bluetooth.status", .string("ready"), [
                message("bluetooth.none", .bool(true), "No paired devices.", "Pair one in System Settings › Bluetooth on the Mac."),
                when("bluetooth.any", .bool(true), [
                    .list(ListNode(label: "Bluetooth Devices", bind: .collection("bluetooth.devices"), row: row(buttons: true),
                                   limit: limit, emptyText: "", showsAll: true, growLimit: growLimit, columns: columns,
                                   spokenField: "spoken", footer: "Pair new devices in System Settings › Bluetooth on the Mac.",
                                   groupField: "group")),
                ]),
            ]),
            message("bluetooth.status", .string("off"), "Bluetooth is off on the Mac.", "Devices appear here when it’s on."),
            message("bluetooth.status", .string("denied"), "Bluetooth isn’t allowed yet",
                    "Allow Bluetooth for MacBridge in System Settings › Privacy & Security on the Mac."),
        ]))
    }

    /// Small (X3): two connected devices, lowest battery first; one device
    /// large with its bar; or how many are paired.
    static let small: UINode = .stack(StackNode(axis: .vertical, spacing: .small, children: [
        when("bluetooth.status", .string("ready"), [
            when("bluetooth.many", .bool(true), [
                .list(ListNode(bind: .collection("bluetooth.connected"), row: row(buttons: false), limit: 2, emptyText: "",
                               spokenField: "spoken")),
                .value(ValueNode(bind: .state("bluetooth.moreText"), format: .number, style: .footnote)),
            ]),
            when("bluetooth.single", .bool(true), [
                .stack(StackNode(axis: .horizontal, spacing: .small, children: [
                    .symbol(SymbolNode(name: "wave.3.right", label: "Device", bind: .state("bluetooth.singleSymbol"), labelColour: true)),
                    .value(ValueNode(bind: .state("bluetooth.singleName"), format: .number, style: .subheadline)),
                ])),
                when("bluetooth.singleHasBattery", .bool(true), [
                    .value(ValueNode(label: "Battery", bind: .state("bluetooth.singleBattery"), format: .percent, style: .display)),
                    .progress(ProgressNode(label: "Battery", bind: .state("bluetooth.singleBattery"), range: [0, 100],
                                           format: .percent, levelBind: .state("bluetooth.singleLevel"), barOnly: true)),
                ]),
                when("bluetooth.singleNoBattery", .bool(true), [.text(TextNode(text: "Connected", style: .footnote))]),
            ]),
            message("bluetooth.nothingConnected", .bool(true), "Nothing connected",
                    .value(ValueNode(bind: .state("bluetooth.pairedText"), format: .number, style: .footnote))),
            message("bluetooth.none", .bool(true), "No paired devices", "Pair one on the Mac."),
        ]),
        message("bluetooth.status", .string("off"), "Bluetooth is off", "Turn it on at the Mac."),
        message("bluetooth.status", .string("denied"), "Not allowed yet", "Allow it in System Settings on the Mac."),
    ]))

    /// For companions before level 8: the level 3 rows ("Connected · 80%").
    static let legacyRow: UINode = .stack(StackNode(axis: .horizontal, children: [
        .symbol(SymbolNode(name: "dot.radiowaves.left.and.right", label: "Device", bind: .item("symbol"), tile: true)),
        .value(ValueNode(bind: .item("label"), format: .number)),
        .badge(BadgeNode(bind: .item("status"))),
    ] + buttons))

    static let legacy: UINode = .stack(StackNode(axis: .vertical, spacing: .small, children: [
        when("bluetooth.status", .string("ready"), [
            .list(ListNode(label: "Bluetooth Devices", bind: .collection("bluetooth.devices"), row: legacyRow,
                           limit: 4, emptyText: "No paired devices.", showsAll: true)),
        ]),
        when("bluetooth.status", .string("off"), [.text(TextNode(text: "Bluetooth is off", style: .headline))]),
        when("bluetooth.status", .string("denied"), [.text(TextNode(text: "Bluetooth isn’t allowed yet", style: .headline))]),
    ]))

    /// Medium: 3 rows (iPad 212 pt), growing to 4 on iPhone. Large: 5 rows,
    /// two columns of 5 on iPad (X12).
    public static let devices = WidgetDefinition(
        id: "bluetooth.devices", minRendererLevel: 8, title: "Bluetooth",
        root: devices(limit: 20), fallback: legacy,
        summary: "Connect and disconnect the Mac’s Bluetooth devices", symbol: "dot.radiowaves.left.and.right",
        sizes: [.small, .medium, .large],
        layouts: [.small: small, .medium: devices(limit: 3, growLimit: 4), .large: devices(limit: 5, columns: 2)])

    public static let all = [devices]
}
