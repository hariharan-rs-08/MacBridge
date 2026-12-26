import BridgeProtocol

/// The Claude widget (2026-12-26): a Pro, Max or Ultra plan's 5-hour and
/// weekly usage limits, from the `claude` state topic (`ClaudeUsageState`).
/// Small and medium only (the AI cards' design, 2026-12-26).
public enum ClaudeWidgets {
    static func vstack(_ children: [UINode], _ spacing: Spacing = .small) -> UINode {
        .stack(StackNode(axis: .vertical, spacing: spacing, children: children))
    }

    /// Shown only while `claude.status` is `status`.
    static func when(_ status: String, _ children: [UINode]) -> UINode {
        .stack(StackNode(axis: .vertical, spacing: .small, children: children,
                         whenState: ConfigCondition(key: "claude.status", equals: .string(status))))
    }

    static func text(_ bind: String, _ style: TextStyle) -> UINode {
        .value(ValueNode(bind: .state(bind), format: .number, style: style))
    }

    /// One limit: its bar in the level's colour (green, orange, red), and
    /// below it when it resets (not on small cards).
    static func limit(_ label: String, _ key: String, withReset: Bool) -> UINode {
        let bar: UINode = .progress(ProgressNode(label: label, bind: .state("claude.\(key)"), range: [0, 100], format: .percent,
                                                 levelBind: .state("claude.\(key)Band")))
        return withReset ? vstack([bar, text("claude.\(key)Reset", .footnote)]) : bar
    }

    static func limits(withReset: Bool) -> [UINode] {
        [limit("5-hour limit", "fiveHour", withReset: withReset), limit("Weekly limit", "weekly", withReset: withReset)]
    }

    static let waiting = when("waiting", [
        .text(TextNode(text: "Waiting for Claude Code", style: .headline)),
        .text(TextNode(text: "Your plan’s usage limits show after Claude Code’s next reply on this Mac.", style: .footnote)),
    ])

    static let off = when("off", [
        .text(TextNode(text: "Not connected", style: .headline)),
        .text(TextNode(text: "On your Mac, open MacBridge Settings › Claude and connect Claude Code.", style: .footnote)),
    ])

    /// Small and medium share the design (`AIUsageCard`); medium is wider.
    static let card: UINode = vstack([
        AIUsageCard.logo(.claude, fallback: "sparkle", label: "Claude"),
        when("ready", [AIUsageCard.limits("claude")]),
        waiting, off,
    ])

    /// Companions before level 6: the level 4 card (bars with labels).
    static let level4Card: UINode = vstack([
        when("ready", limits(withReset: true) + [text("claude.updated", .caption)]),
        waiting, off,
    ])

    public static let usage = WidgetDefinition(
        id: "claude.usage", minRendererLevel: 6, title: "Claude",
        root: card, fallback: level4Card,
        summary: "Plan usage limits", symbol: "sparkle", sizes: [.small, .medium],
        layouts: [.small: card, .medium: card], image: BundledIcon.claude.rawValue)

    public static let all = [usage]
}
