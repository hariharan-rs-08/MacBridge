import BridgeProtocol

/// The AI usage cards' design (Claude, Antigravity; 2026-12-26), the same
/// at small and medium (medium is only wider): the logo and name in the
/// title row, then per limit the percent used in large type with the
/// limit's icon at the trailing edge, a bar in the level's colour (green,
/// orange from 75%, red from 90%) and when it resets. Renderer level 6
/// (built-in logos and icons, trailing icon).
///
/// Reads `<topic>.fiveHour` and `<topic>.weekly` (percent used), with
/// `…Band` and `…Reset`, from the state topic.
enum AIUsageCard {
    static func vstack(_ children: [UINode], _ spacing: Spacing = .small, whenState: ConfigCondition? = nil) -> UINode {
        .stack(StackNode(axis: .vertical, spacing: spacing, children: children, whenState: whenState))
    }

    /// The card's logo at the start of the title row; `fallback` is the SF
    /// Symbol companions without the logo draw.
    static func logo(_ icon: BundledIcon, fallback: String, label: String) -> UINode {
        .symbol(SymbolNode(name: fallback, label: label, inTitleRow: true, image: icon.rawValue))
    }

    static let fiveHourIcon = SymbolNode(name: "clock", label: "5-hour limit", image: BundledIcon.fiveHourLimit.rawValue, labelColour: true)
    static let weeklyIcon = SymbolNode(name: "calendar.badge.clock", label: "Weekly limit", labelColour: true)

    /// One limit: "45%" … icon, the bar, "Resets 7:00 PM".
    static func limit(_ topic: String, _ key: String, _ label: String, icon: SymbolNode, whenState: ConfigCondition? = nil) -> UINode {
        vstack([
            .stack(StackNode(axis: .horizontal, spacing: .small, children: [
                .value(ValueNode(label: "\(label) used", bind: .state("\(topic).\(key)"), format: .percent, style: .display)),
                .symbol(icon),
            ], spread: true)),
            .progress(ProgressNode(label: label, bind: .state("\(topic).\(key)"), range: [0, 100], format: .percent,
                                   levelBind: .state("\(topic).\(key)Band"), barOnly: true)),
            .value(ValueNode(label: "\(label) resets", bind: .state("\(topic).\(key)Reset"), format: .number, style: .footnote)),
        ], whenState: whenState)
    }

    static func limits(_ topic: String, fiveHourWhen: ConfigCondition? = nil) -> UINode {
        vstack([
            limit(topic, "fiveHour", "5-hour limit", icon: fiveHourIcon, whenState: fiveHourWhen),
            limit(topic, "weekly", "Weekly limit", icon: weeklyIcon),
        ], .medium)
    }
}
