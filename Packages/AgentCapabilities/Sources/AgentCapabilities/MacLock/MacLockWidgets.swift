import BridgeProtocol

/// Mac Lock (2026-12-29): whether the Mac is locked, its display and what
/// keeps it awake, with Lock, Wake and Keep Awake. Small and medium.
/// No Unlock: macOS unlocks only with the password, Touch ID or an Apple Watch.
public enum MacLockWidgets {
    static let lock = ActionRef(op: OperationID.systemLock.rawValue, expect: ["system.lock": .string("locked")],
                                failureText: "The Mac didn’t lock.")
    static let wake = ActionRef(op: OperationID.systemWake.rawValue, expect: ["system.display": .string("on")],
                                failureText: "The Mac’s screen didn’t wake.")
    static let keepAwake = ActionRef(op: OperationID.systemKeepAwake.rawValue,
                                     params: ["on": .controlValue, "duration": .string("$config.duration")],
                                     failureText: "The Mac can’t be kept awake right now.")

    static let durationOption = WidgetOption.picker("duration", "Keep awake for", default: "60", choices: [
        OptionChoice(id: "60", label: "1 hour"),
        OptionChoice(id: "180", label: "3 hours"),
        OptionChoice(id: "0", label: "Until turned off"),
    ])

    static func when(_ key: String, _ value: String, _ children: [UINode]) -> UINode {
        .stack(StackNode(axis: .horizontal, spacing: .small, children: children,
                         whenState: ConfigCondition(key: key, equals: .string(value))))
    }

    /// The lock symbol and "Locked" / "Unlocked" in the title row.
    static let titleRow: [UINode] = [
        .symbol(SymbolNode(name: "lock.open.fill", label: "Lock", bind: .state("system.lockSymbol"), inTitleRow: true)),
        .badge(BadgeNode(bind: .state("system.lockLabel"), inTitleRow: true, levels: ["Locked": .normal])),
    ]

    /// Lock while unlocked, Wake while the display is off, and Keep Awake.
    static let buttons: UINode = .stack(StackNode(axis: .horizontal, spacing: .small, children: [
        when("system.lock", "unlocked", [
            .button(ButtonNode(label: "Lock", symbol: "lock.fill", action: lock, role: .standard, progressLabel: "Locking…")),
        ]),
        when("system.display", "off", [
            .button(ButtonNode(label: "Wake", symbol: "sun.max", action: wake, role: .standard, progressLabel: "Waking…")),
        ]),
        .toggle(ToggleNode(label: "Keep Awake", bind: .state("system.keepAwake"), action: keepAwake,
                           symbol: "cup.and.saucer", onSymbol: "cup.and.saucer.fill", iconOnly: true)),
    ], spread: true))

    static let small: UINode = .stack(StackNode(axis: .vertical, spacing: .small, children: titleRow + [
        .value(ValueNode(bind: .state("system.lockLabel"), format: .number, style: .title)),
        .value(ValueNode(bind: .state("system.lockDetail"), format: .number, style: .footnote)),
        buttons,
    ]))

    static let medium: UINode = .stack(StackNode(axis: .vertical, spacing: .small, children: titleRow + [
        .value(ValueNode(bind: .state("system.lockLabel"), format: .number, style: .title)),
        .value(ValueNode(bind: .state("system.lockDetail"), format: .number, style: .footnote)),
        .value(ValueNode(bind: .state("system.displayText"), format: .number, style: .subheadline)),
        .value(ValueNode(bind: .state("system.awakeText"), format: .number, style: .footnote)),
        buttons,
    ]))

    public static let lockCard = WidgetDefinition(
        id: "system.lock", minRendererLevel: 6, title: "Mac Lock", root: medium,
        summary: "Lock the Mac, wake its screen and keep it awake", symbol: "lock", sizes: [.small, .medium],
        layouts: [.small: small, .medium: medium], options: [durationOption])

    public static let all = [lockCard]
}
