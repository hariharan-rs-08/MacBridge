import BridgeProtocol

/// The Antigravity widget: 5-hour and weekly quota as percent used, from the
/// `antigravity` state topic (`AntigravityUsageState`). Small and medium
/// show the group of models closest to a limit; large shows each group
/// (`AIUsageCard`, 2026-12-30 design; renderer level 9).
public enum AntigravityWidgets {
    static let status = "antigravity.status"

    static func when(_ value: String, _ children: [UINode]) -> UINode {
        AIUsageCard.vstack(children, .medium, whenState: ConfigCondition(key: status, equals: .string(value)))
    }

    /// What isn't set up, and what to do on the Mac (shorter on small cards).
    static func messages(small: Bool) -> [UINode] {
        [
            AIUsageCard.message(status, "loading", title: "Checking Antigravity…", detail: nil),
            AIUsageCard.message(status, "off", title: "Antigravity CLI isn’t installed", detail: AIUsageCard.note(small
                ? "Set it up in MacBridge on your Mac."
                : "On your Mac, open MacBridge Settings › Antigravity to install it.")),
            AIUsageCard.message(status, "signedOut", title: "Not signed in",
                                detail: AIUsageCard.note("Sign in to Antigravity CLI on your Mac.")),
            AIUsageCard.message(status, "error", title: "Couldn’t read the quota",
                                detail: .value(ValueNode(bind: .state("antigravity.message"), format: .number, style: .footnote))),
        ]
    }

    static let logo = AIUsageCard.logo(.antigravity, fallback: "atom", label: "Antigravity")
    /// "Gemini models" at the end of the title row (medium).
    static let groupName: UINode = .badge(BadgeNode(bind: .state("antigravity.group"), inTitleRow: true))
    static let hasFiveHour = "antigravity.hasFiveHour"

    static let small: UINode = AIUsageCard.vstack(
        [logo, when("ready", [AIUsageCard.compactLimits("antigravity", hasFiveHour: hasFiveHour)])] + messages(small: true))

    static let medium: UINode = AIUsageCard.vstack(
        [logo, groupName, when("ready", [AIUsageCard.columns("antigravity", hasFiveHour: hasFiveHour)])] + messages(small: false))

    /// One group of models: its name, then its two limits side by side.
    static func group(_ slot: Int) -> UINode {
        let prefix = "antigravity.g\(slot)"
        return AIUsageCard.vstack([
            .value(ValueNode(bind: .state("\(prefix).name"), format: .number, style: .headline)),
            AIUsageCard.columns(prefix, hasFiveHour: "\(prefix).hasFiveHour"),
        ], whenState: ConfigCondition(key: "\(prefix).shown", equals: .bool(true)))
    }

    /// Large: every group; side by side when the card is wide (iPad).
    static let large: UINode = AIUsageCard.vstack(
        [logo, when("ready", [.grid(GridNode(columns: 2, children: [group(1), group(2)], minColumnWidth: 270))])]
            + messages(small: false))

    /// Companions before level 9: the 2026-12-26 card.
    static let level6Card: UINode = AIUsageCard.vstack([
        logo,
        .badge(BadgeNode(bind: .state("antigravity.group"), inTitleRow: true)),
        when("ready", [AIUsageCard.level6Limits("antigravity", fiveHourWhen: ConfigCondition(key: hasFiveHour, equals: .bool(true)))]),
    ] + [("loading", "Checking Antigravity"), ("off", "Antigravity CLI not installed"), ("signedOut", "Not signed in"),
         ("error", "Couldn’t read the quota")].map { value, title in
        .stack(StackNode(axis: .vertical, spacing: .small, children: [
            .text(TextNode(text: title, style: .headline)),
            .value(ValueNode(bind: .state("antigravity.message"), format: .number, style: .footnote)),
        ], whenState: ConfigCondition(key: status, equals: .string(value)), centred: true))
    })

    public static let usage = WidgetDefinition(
        id: "antigravity.usage", minRendererLevel: 9, title: "Antigravity",
        root: small, fallback: level6Card,
        summary: "Gemini, Claude and GPT quota used", symbol: "atom", sizes: [.small, .medium, .large],
        layouts: [.small: small, .medium: medium, .large: large], image: BundledIcon.antigravity.rawValue)

    public static let all = [usage]
}
