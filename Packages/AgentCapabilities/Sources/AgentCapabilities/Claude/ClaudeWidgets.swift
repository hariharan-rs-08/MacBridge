import BridgeProtocol

/// The Claude widget: a Pro, Max or Ultra plan's 5-hour and weekly usage
/// limits, from the `claude` state topic (`ClaudeUsageState`). Small and
/// medium (`AIUsageCard`, 2026-12-30 design; renderer level 9).
public enum ClaudeWidgets {
    static let status = "claude.status"

    static func when(_ value: String, _ children: [UINode]) -> UINode {
        AIUsageCard.vstack(children, .medium, whenState: ConfigCondition(key: status, equals: .string(value)))
    }

    /// What isn't set up, and what to do on the Mac (shorter on small cards).
    static func messages(small: Bool) -> [UINode] {
        [
            AIUsageCard.message(status, "notInstalled", title: "Claude Code isn’t installed", detail: AIUsageCard.note(small
                ? "Install Claude Code on your Mac."
                : "Install Claude Code on your Mac, then connect it in MacBridge Settings › Claude.")),
            AIUsageCard.message(status, "off", title: "Not connected", detail: AIUsageCard.note(small
                ? "Set it up in MacBridge on your Mac."
                : "On your Mac, open MacBridge Settings › Claude and connect Claude Code.")),
            AIUsageCard.message(status, "waiting", title: "Waiting for Claude Code", detail: AIUsageCard.note(small
                ? "Limits show after its next reply."
                : "Your plan’s usage limits show after Claude Code’s next reply on this Mac.")),
        ]
    }

    static let logo = AIUsageCard.logo(.claude, fallback: "sparkle", label: "Claude")

    static let small: UINode = AIUsageCard.vstack([logo, when("ready", [AIUsageCard.compactLimits("claude")])] + messages(small: true))

    static let medium: UINode = AIUsageCard.vstack([logo, when("ready", [AIUsageCard.columns("claude")])] + messages(small: false))

    /// Companions before level 9: the 2026-12-26 card.
    static let level6Card: UINode = AIUsageCard.vstack([
        logo,
        when("ready", [AIUsageCard.level6Limits("claude")]),
        when("waiting", [
            .text(TextNode(text: "Waiting for Claude Code", style: .headline)),
            .text(TextNode(text: "Your plan’s usage limits show after Claude Code’s next reply on this Mac.", style: .footnote)),
        ]),
        when("off", [
            .text(TextNode(text: "Not connected", style: .headline)),
            .text(TextNode(text: "On your Mac, open MacBridge Settings › Claude and connect Claude Code.", style: .footnote)),
        ]),
        when("notInstalled", [
            .text(TextNode(text: "Claude Code isn’t installed", style: .headline)),
            .text(TextNode(text: "Install Claude Code on your Mac.", style: .footnote)),
        ]),
    ])

    public static let usage = WidgetDefinition(
        id: "claude.usage", minRendererLevel: 9, title: "Claude",
        root: small, fallback: level6Card,
        summary: "Plan usage limits", symbol: "sparkle", sizes: [.small, .medium],
        layouts: [.small: small, .medium: medium], image: BundledIcon.claude.rawValue)

    public static let all = [usage]
}
