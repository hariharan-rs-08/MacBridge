import BridgeProtocol

/// The Antigravity widget (2026-12-26): the most-used model group's 5-hour
/// and weekly quota, as percent used, from the `antigravity` state topic.
/// Small and medium only (the AI cards' design, `AIUsageCard`).
public enum AntigravityWidgets {
    static func vstack(_ children: [UINode], _ spacing: Spacing = .small) -> UINode {
        .stack(StackNode(axis: .vertical, spacing: spacing, children: children))
    }

    static func when(_ status: String, _ children: [UINode]) -> UINode {
        .stack(StackNode(axis: .vertical, spacing: .small, children: children,
                         whenState: ConfigCondition(key: "antigravity.status", equals: .string(status))))
    }

    /// A problem, centred in the card, up to 3 lines (level 6 `centred`).
    static func message(_ status: String, _ title: String) -> UINode {
        .stack(StackNode(axis: .vertical, spacing: .small, children: [
            .text(TextNode(text: title, style: .headline)),
            .value(ValueNode(bind: .state("antigravity.message"), format: .number, style: .footnote)),
        ], whenState: ConfigCondition(key: "antigravity.status", equals: .string(status)), centred: true))
    }

    static let states: [UINode] = [
        message("loading", "Checking Antigravity"),
        message("off", "Antigravity CLI not installed"),
        message("signedOut", "Not signed in"),
        message("error", "Couldn’t read the quota"),
    ]

    /// Small and medium share the design; medium is wider. The group's name
    /// ("Gemini") sits at the end of the title row.
    static let card: UINode = vstack([
        AIUsageCard.logo(.antigravity, fallback: "atom", label: "Antigravity"),
        .badge(BadgeNode(bind: .state("antigravity.group"), inTitleRow: true)),
        when("ready", [AIUsageCard.limits("antigravity",
                                          fiveHourWhen: ConfigCondition(key: "antigravity.hasFiveHour", equals: .bool(true)))]),
    ] + states)

    /// Companions before level 6: labelled bars.
    static let level4Card: UINode = vstack([
        when("ready", [
            .value(ValueNode(bind: .state("antigravity.group"), format: .number, style: .subheadline)),
            .progress(ProgressNode(label: "5-hour limit", bind: .state("antigravity.fiveHour"), range: [0, 100], format: .percent,
                                   levelBind: .state("antigravity.fiveHourBand"))),
            .progress(ProgressNode(label: "Weekly limit", bind: .state("antigravity.weekly"), range: [0, 100], format: .percent,
                                   levelBind: .state("antigravity.weeklyBand"))),
        ]),
    ] + states)

    public static let usage = WidgetDefinition(
        id: "antigravity.usage", minRendererLevel: 6, title: "Antigravity",
        root: card, fallback: level4Card,
        summary: "Gemini, Claude and GPT quota used", symbol: "atom", sizes: [.small, .medium],
        layouts: [.small: card, .medium: card], image: BundledIcon.antigravity.rawValue)

    public static let all = [usage]
}
