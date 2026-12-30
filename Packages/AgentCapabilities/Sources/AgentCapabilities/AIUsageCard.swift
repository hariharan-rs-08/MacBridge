import BridgeProtocol
import Foundation

/// The AI usage cards' design (Claude, Antigravity; 2026-12-30, renderer
/// level 9). Always percent used.
///
/// - Small: per limit, the icon, its short name and the percent on one
///   line, the bar, when it resets.
/// - Medium: the two limits side by side, each "34% used" in large type.
/// - Large (Antigravity): each group of models with both limits; groups
///   side by side when the card is wide enough (iPad).
///
/// The bar is the app colour, orange from 80%, red at 100%; no warning
/// icon or words on the card, but VoiceOver says "Almost out" or "Used up".
///
/// Reads `<prefix>.fiveHour` and `<prefix>.weekly` (percent used) with
/// `…Band`, `…Spoken` and `…Reset` (`UsageLimit`).
enum AIUsageCard {
    static func vstack(_ children: [UINode], _ spacing: Spacing = .small, whenState: ConfigCondition? = nil) -> UINode {
        .stack(StackNode(axis: .vertical, spacing: spacing, children: children, whenState: whenState))
    }

    /// The card's logo at the start of the title row; `fallback` is the SF
    /// Symbol companions without the logo draw.
    static func logo(_ icon: BundledIcon, fallback: String, label: String) -> UINode {
        .symbol(SymbolNode(name: fallback, label: label, inTitleRow: true, image: icon.rawValue))
    }

    /// The limits' own icons (kept from the 2026-12-26 cards).
    static func icon(weekly: Bool) -> SymbolNode {
        weekly
            ? SymbolNode(name: "calendar.badge.clock", label: "Weekly limit", small: true)
            : SymbolNode(name: "clock", label: "5-hour limit", image: BundledIcon.fiveHourLimit.rawValue, small: true)
    }

    static func names(weekly: Bool) -> (short: String, long: String) {
        weekly ? ("Weekly", "Weekly limit") : ("5-hour", "5-hour limit")
    }

    static func key(_ prefix: String, weekly: Bool) -> String {
        "\(prefix).\(weekly ? "weekly" : "fiveHour")"
    }

    static func bar(_ key: String, label: String, caption: String? = nil) -> UINode {
        .progress(ProgressNode(label: label, bind: .state(key), range: [0, 100], format: .percent,
                               levelBind: .state("\(key)Band"), barOnly: caption == nil ? true : nil,
                               caption: caption, spoken: .state("\(key)Spoken")))
    }

    static func reset(_ key: String, label: String) -> UINode {
        .value(ValueNode(label: "\(label) resets", bind: .state("\(key)Reset"), format: .number, style: .footnote))
    }

    /// Small: "◷ 5-hour … 34%", the bar, "Resets in 2 h 10 min".
    static func compact(_ prefix: String, weekly: Bool) -> UINode {
        let key = key(prefix, weekly: weekly), name = names(weekly: weekly)
        return vstack([
            .stack(StackNode(axis: .horizontal, spacing: .small, children: [
                .symbol(icon(weekly: weekly)),
                .text(TextNode(text: name.short, style: .subheadline)),
                .value(ValueNode(label: "\(name.long) used", bind: .state(key), format: .percent, style: .title)),
            ], spread: true)),
            bar(key, label: name.long),
            reset(key, label: name.long),
        ])
    }

    /// Medium and large: "◷ 5-hour limit", "34% used" with its bar, the reset.
    static func column(_ prefix: String, weekly: Bool) -> UINode {
        let key = key(prefix, weekly: weekly), name = names(weekly: weekly)
        return vstack([
            .stack(StackNode(axis: .horizontal, spacing: .small, children: [
                .symbol(icon(weekly: weekly)),
                .text(TextNode(text: name.long, style: .subheadline)),
            ])),
            bar(key, label: "\(name.long) used", caption: "used"),
            reset(key, label: name.long),
        ])
    }

    /// Small: the two limits one above the other. `hasFiveHour` (Antigravity's
    /// Free plan has only the weekly limit) hides the 5-hour limit.
    static func compactLimits(_ prefix: String, hasFiveHour: String? = nil) -> UINode {
        let five = compact(prefix, weekly: false)
        return vstack([
            hasFiveHour.map { vstack([five], whenState: ConfigCondition(key: $0, equals: .bool(true))) } ?? five,
            compact(prefix, weekly: true),
        ], .medium)
    }

    /// Medium and large: the two limits side by side, or the weekly alone.
    static func columns(_ prefix: String, hasFiveHour: String? = nil) -> UINode {
        let both: UINode = .grid(GridNode(columns: 2, children: [column(prefix, weekly: false), column(prefix, weekly: true)]))
        guard let hasFiveHour else { return both }
        return vstack([
            vstack([both], whenState: ConfigCondition(key: hasFiveHour, equals: .bool(true))),
            vstack([column(prefix, weekly: true)], whenState: ConfigCondition(key: hasFiveHour, equals: .bool(false))),
        ])
    }

    /// A set-up problem: what's wrong, then what to do on the Mac.
    static func message(_ statusKey: String, _ status: String, title: String, detail: UINode?) -> UINode {
        vstack([.text(TextNode(text: title, style: .headline))] + (detail.map { [$0] } ?? []),
               whenState: ConfigCondition(key: statusKey, equals: .string(status)))
    }

    static func note(_ text: String) -> UINode {
        .text(TextNode(text: text, style: .footnote))
    }

    // MARK: Before level 9

    /// The 2026-12-26 card, for companions before level 9: per limit the
    /// percent with the limit's icon at the trailing edge, the bar, the reset.
    static func level6Limit(_ prefix: String, weekly: Bool, whenState: ConfigCondition? = nil) -> UINode {
        let key = key(prefix, weekly: weekly), label = names(weekly: weekly).long
        var icon = icon(weekly: weekly)
        icon.small = nil
        icon.labelColour = true
        return vstack([
            .stack(StackNode(axis: .horizontal, spacing: .small, children: [
                .value(ValueNode(label: "\(label) used", bind: .state(key), format: .percent, style: .display)),
                .symbol(icon),
            ], spread: true)),
            .progress(ProgressNode(label: label, bind: .state(key), range: [0, 100], format: .percent,
                                   levelBind: .state("\(key)Band"), barOnly: true)),
            .value(ValueNode(label: "\(label) resets", bind: .state("\(key)Reset"), format: .number, style: .footnote)),
        ], whenState: whenState)
    }

    static func level6Limits(_ prefix: String, fiveHourWhen: ConfigCondition? = nil) -> UINode {
        vstack([
            level6Limit(prefix, weekly: false, whenState: fiveHourWhen),
            level6Limit(prefix, weekly: true),
        ], .medium)
    }
}

/// The words and levels the AI usage cards show for one limit.
enum UsageLimit {
    /// The bar's level: `calm` (the app colour) under 80%, `warning` under
    /// 100%, else `critical`.
    static func band(_ percent: Double) -> String {
        percent >= 100 ? "critical" : percent >= 80 ? "warning" : "calm"
    }

    /// What VoiceOver adds after the percentage.
    static func spoken(_ percent: Double) -> String {
        percent >= 100 ? String(localized: "Used up") : percent >= 80 ? String(localized: "Almost out") : ""
    }

    /// "Resets in 2 h 10 min" while the 5-hour limit runs; the clock time
    /// once it's used up and for the weekly limit ("Resets at 16:30",
    /// "Resets Thu 09:00"). An unused limit starts with the next message.
    /// The state hub sends it again every 10 s, so the countdown stays current.
    static func resetText(_ reset: Date?, used: Double, weekly: Bool, now: Date) -> String {
        guard let reset, reset > now, used > 0 || weekly else {
            return used <= 0 ? String(localized: "Starts when you use it") : ""
        }
        if weekly || used >= 100 {
            if Calendar.current.isDate(reset, inSameDayAs: now) {
                return String(localized: "Resets at \(reset.formatted(.dateTime.hour().minute()))")
            }
            return String(localized: "Resets \(reset.formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
        }
        let minutes = max(1, Int((reset.timeIntervalSince(now) / 60).rounded(.up)))
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return String(localized: "Resets in \(rest) min") }
        if rest == 0 { return String(localized: "Resets in \(hours) h") }
        return String(localized: "Resets in \(hours) h \(rest) min")
    }

    /// The state items for one limit: percent, band, spoken words, reset.
    static func items(_ key: String, percent: Double, reset: Date?, weekly: Bool, now: Date) -> [String: StateItem] {
        [
            key: .number(percent.rounded()),
            "\(key)Band": .text(band(percent)),
            "\(key)Spoken": .text(spoken(percent)),
            "\(key)Reset": .text(resetText(reset, used: percent, weekly: weekly, now: now)),
        ]
    }
}
