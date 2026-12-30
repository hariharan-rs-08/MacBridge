import BridgeDesign
import BridgeProtocol
import SwiftUI

struct TextView: View {
    let node: TextNode

    var body: some View {
        let style = node.style ?? .body
        Text(node.text)
            .font(style.font)
            .foregroundStyle(style == .caption || style == .footnote ? Theme.secondaryLabel : Theme.label)
            .lineLimit(centred ? 3 : nil)
            .multilineTextAlignment(centred ? .center : .leading)
    }

    @Environment(\.centredText) private var centred
}

struct ValueView: View {
    let node: ValueNode
    let source: any WidgetDataSource
    let row: Row?
    let depth: Int
    @Environment(\.widgetsAreStale) private var stale
    @Environment(\.promotesValues) private var promotesValues
    @Environment(\.rowRole) private var rowRole
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.widgetConfiguration) private var configuration
    @Environment(\.centredText) private var centred

    var body: some View {
        let value = currentValue(node.bind, source, row: row)
        let text = value.map { Formatting.string($0, node.format) } ?? currentText(node.bind, source, row: row) ?? "–"
        let level = value.map { Formatting.level($0, node.thresholds, configuration: configuration) } ?? .normal
        content(text: text, level: level)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(node.label ?? "")
            .accessibilityValue(spoken(text + level.spoken + inlineSpoken, stale: stale))
    }

    /// Level 8: ", reachable on the network" for the symbol beside the text.
    private var inlineSpoken: String {
        guard let text = node.inline?.spokenText(source, row: row), !text.isEmpty else { return "" }
        return ", " + text
    }

    @ViewBuilder
    private func content(text: String, level: ThresholdLevel) -> some View {
        if node.style != nil || node.marquee == true {
            // Level 3: a text value in a text style (a song's title and artist).
            let style = node.style ?? .body
            if text.isEmpty {
                // Nothing to say right now (no time from macOS): no line at all.
                EmptyView()
            } else if style == .display {
                // Level 4: Battery's "51%", the unit as large as the number.
                DisplayNumber(text: text)
            } else if node.marquee == true {
                MarqueeText(text: text, font: style.valueFont, colour: style.valueColour)
            } else if centred {
                // Level 6: a centred message, up to 3 lines.
                Text(text).font(style.valueFont).foregroundStyle(style.valueColour)
                    .lineLimit(3).truncationMode(.tail)
                    .multilineTextAlignment(.center)
            } else if style == .subheadline || style == .footnote {
                // Short status text: as wide as it is, so a second part can follow
                // on the same line (Battery's "Not charging • On battery").
                Text(text).font(style.valueFont).foregroundStyle(style.valueColour)
                    .lineLimit(1).truncationMode(.tail)
            } else {
                Text(text).font(style.valueFont).foregroundStyle(style.valueColour)
                    .lineLimit(2).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if rowRole == .title {
            // Level 8: a tone and a symbol with the name (V15).
            InlineSymbolText(text: text, font: .subheadline.weight(.semibold),
                             colour: Tone.colour(node.tone, source, row: row) ?? Theme.label,
                             inline: node.inline, source: source, row: row)
        } else if let label = node.label, promotesValues, depth == 1, row == nil {
            // A primary value: Network's Down and Up.
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) {
                    Text(label).font(.footnote).foregroundStyle(Theme.secondaryLabel)
                    PrimaryNumber(text: text)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.close) {
                    Text(label).font(.footnote).foregroundStyle(Theme.secondaryLabel)
                    PrimaryNumber(text: text, font: .title2.weight(.bold))
                }
            }
        } else if let label = node.label {
            // A secondary row: label left, value right (D3); stacked at the
            // largest text sizes (S20).
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) {
                    Text(label).font(.footnote).foregroundStyle(Theme.secondaryLabel)
                    valueText(text, level: level)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.related) {
                    Text(label).font(.footnote).foregroundStyle(Theme.secondaryLabel)
                    Spacer(minLength: 8)
                    valueText(text, level: level)
                }
            }
        } else {
            valueText(text, level: level)
        }
    }

    @ViewBuilder
    private func valueText(_ text: String, level: ThresholdLevel) -> some View {
        if level == .normal {
            Text(text)
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.label)
        } else {
            // A threshold value: the triangle and colour; the label is the word.
            ThresholdLabel(level: level, text: text).monospacedDigit()
        }
    }
}

struct GaugeView: View {
    let node: GaugeNode
    let source: any WidgetDataSource
    let row: Row?
    @Environment(\.appColour) private var appColour
    @Environment(\.widgetsAreStale) private var stale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.widgetConfiguration) private var configuration
    @ScaledMetric(relativeTo: .title) private var ringSize: CGFloat = 96

    var body: some View {
        let lower = node.range[0], upper = node.range[1]
        let value = currentValue(node.bind, source, row: row)
        let clamped = min(max(value ?? lower, lower), upper)
        let fraction = upper > lower ? (clamped - lower) / (upper - lower) : 0
        let format = node.format ?? .number
        let text = value.map { Formatting.string($0, format) } ?? "–"
        let level = Formatting.level(clamped, node.thresholds, configuration: configuration)
        // The app colour while normal; threshold colours only past a threshold.
        let colour = level == .normal ? appColour.fill : level.fill
        Group {
            if typeSize.isAccessibilitySize {
                // The ring becomes a bar at the largest text sizes (S20).
                VStack(alignment: .leading, spacing: Theme.Spacing.close) {
                    PrimaryNumber(text: text)
                    Bar(fraction: fraction, colour: colour)
                    if level != .normal { ThresholdLabel(level: level) }
                }
            } else {
                VStack(spacing: Theme.Spacing.close) {
                    ZStack {
                        Circle().stroke(Theme.tertiaryFill, lineWidth: ringSize * 0.11)
                        Circle()
                            .trim(from: 0, to: fraction)
                            .stroke(colour, style: StrokeStyle(lineWidth: ringSize * 0.11, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        PrimaryNumber(text: text)
                            .padding(ringSize * 0.14)
                    }
                    .frame(width: ringSize, height: ringSize)
                    .padding(ringSize * 0.055)
                    if level != .normal { ThresholdLabel(level: level) }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.label)
        .accessibilityValue(spoken(text + level.spoken, stale: stale))
    }
}

struct ProgressBarView: View {
    let node: ProgressNode
    let source: any WidgetDataSource
    let row: Row?
    @Environment(\.appColour) private var appColour
    @Environment(\.widgetsAreStale) private var stale
    @Environment(\.widgetTitle) private var widgetTitle
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let range = node.range ?? [0, 1]
        let value = currentValue(node.bind, source, row: row)
        let clamped = min(max(value ?? range[0], range[0]), range[1])
        let fraction = range[1] > range[0] ? (clamped - range[0]) / (range[1] - range[0]) : 0
        let text = value.map { Formatting.string($0, node.format ?? .number) } ?? "–"
        // "Battery 82%" under the title "Battery" repeats it: drop the label.
        // Level 9: a caption ("used") takes the label's place; the label is spoken.
        let label: String? = node.caption
            ?? (node.label.caseInsensitiveCompare(widgetTitle) == .orderedSame ? nil : node.label)
        // Level 4: a level from data colours the fill instead of the app colour.
        let colour = ThresholdLevel.bound(node.levelBind, source, row: row)?.fill ?? appColour.fill
        VStack(alignment: .leading, spacing: Theme.Spacing.close) {
            if node.barOnly == true {
                EmptyView()
            } else if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) {
                    if let label { Text(label).font(.footnote).foregroundStyle(Theme.secondaryLabel) }
                    PrimaryNumber(text: text)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.close) {
                    PrimaryNumber(text: text)
                    if let label { Text(label).font(.footnote).foregroundStyle(Theme.secondaryLabel) }
                }
            }
            Bar(fraction: fraction, colour: colour)
                .animation(.default, value: fraction)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.label)
        .accessibilityValue(spoken(text + extraSpoken, stale: stale))
    }

    /// Level 9: ", Almost out".
    private var extraSpoken: String {
        guard let binding = node.spoken, let words = currentText(binding, source, row: row), !words.isEmpty else { return "" }
        return ", " + words
    }
}

struct BadgeView: View {
    let node: BadgeNode
    let source: any WidgetDataSource
    let row: Row?
    @Environment(\.widgetsAreStale) private var stale
    @Environment(\.rowRole) private var rowRole
    @Environment(\.widgetConfiguration) private var configuration
    @Environment(\.hasTitleRow) private var hasTitleRow

    var body: some View {
        let number = node.bind.flatMap { currentValue($0, source, row: row) }
        let text = node.text ?? node.bind.flatMap { currentText($0, source, row: row) } ?? "–"
        let level: ThresholdLevel? = node.level
            ?? (node.thresholds != nil ? number.map { Formatting.level($0, node.thresholds, configuration: configuration) } : nil)
            ?? node.levels?.first { $0.key.caseInsensitiveCompare(text) == .orderedSame }?.value
            ?? ThresholdLevel.from(text: text)
        let shown = Self.sentenceCase(text)
        let symbol = node.symbols?.first { $0.key.caseInsensitiveCompare(text) == .orderedSame }?.value
        let style = node.style ?? .plain
        if node.inTitleRow == true, hasTitleRow {
            Color.clear
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .preference(key: TitleBadgePreference.self,
                            value: TitleBadge(text: shown, level: level, symbol: symbol, style: style))
        } else if shown.isEmpty {
            // No time from macOS yet: nothing, not an empty chip.
            EmptyView()
        } else if style == .banner {
            FilledBadge(badge: TitleBadge(text: shown, level: level, symbol: symbol, style: style), wide: true)
        } else if style == .chip {
            FilledBadge(badge: TitleBadge(text: shown, level: level, symbol: symbol, style: style), wide: false)
        } else {
            inPlace(shown, level: level)
        }
    }

    private func inPlace(_ shown: String, level: ThresholdLevel?) -> some View {
        Group {
            if node.tone != nil || node.inline != nil || node.busy == true {
                // Level 8: its own colour, a symbol, a spinner (V15).
                let font: Font = rowRole == .caption ? .caption : .footnote
                let toned = Tone.colour(node.tone, source, row: row)
                InlineSymbolText(text: shown, font: toned.map { _ in font.weight(.semibold) } ?? font,
                                 colour: toned ?? Theme.secondaryLabel, inline: node.inline, source: source, row: row,
                                 busy: node.busy == true)
            } else if let level {
                ThresholdLabel(level: level, text: shown,
                               font: rowRole == .caption ? .caption.weight(.semibold) : .footnote.weight(.semibold))
            } else {
                // Not a level (a branch, "Booted"): plain secondary text.
                Text(shown)
                    .font(rowRole == .caption ? .caption : .footnote)
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(shown + (node.tone == nil ? (level?.spoken ?? "") : "") + inlineSpoken, stale: stale))
    }

    private var inlineSpoken: String {
        guard let text = node.inline?.spokenText(source, row: row), !text.isEmpty else { return "" }
        return ", " + text
    }

    /// Level words macOS reports (memory pressure, thermal state).
    static func level(forText text: String) -> ThresholdLevel {
        ThresholdLevel.from(text: text) ?? .normal
    }

    /// "normal" → "Normal"; other text stays as it is.
    static func sentenceCase(_ text: String) -> String {
        guard ThresholdLevel.from(text: text) != nil, let first = text.first, first.isLowercase else { return text }
        return first.uppercased() + text.dropFirst()
    }
}

struct SymbolView: View {
    let node: SymbolNode
    let source: any WidgetDataSource
    let row: Row?
    @Environment(\.appColour) private var appColour
    @Environment(\.rowIsSelected) private var selected
    @Environment(\.hasTitleRow) private var hasTitleRow
    @ScaledMetric(relativeTo: .subheadline) private var tileSize: CGFloat = 30
    /// A built-in icon matches an SF Symbol at body size.
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 20
    @ScaledMetric(relativeTo: .footnote) private var smallIconSize: CGFloat = 15

    private func colour(_ bound: ThresholdLevel?) -> Color {
        bound?.fill ?? node.level?.color
            ?? (node.labelColour == true ? Theme.label : node.small == true ? Theme.secondaryLabel : appColour.text)
    }

    /// The bound name when it is a plausible SF Symbol name, else `name`.
    private var name: String {
        guard let bind = node.bind, let text = currentText(bind, source, row: row), Self.isSymbolName(text) else { return node.name }
        return text
    }

    static func isSymbolName(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 64 && text.allSatisfy { ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "." }
    }

    var body: some View {
        let bound = ThresholdLevel.bound(node.levelBind, source, row: row)
        if node.inTitleRow == true, hasTitleRow {
            // Level 4: the card's title symbol (Battery's level icon).
            Color.clear
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .preference(key: TitleSymbolPreference.self,
                            value: TitleSymbol(name: name, colour: bound?.fill, icon: BundledIcon.available(node.image)))
        } else if node.tile == true {
            // A rounded tile: the app colour on the selected row (WOutput).
            Image(systemName: name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? appColour.onFill : Theme.secondaryLabel)
                .frame(width: tileSize, height: tileSize)
                .background(selected ? appColour.fill : Theme.tertiaryFill,
                            in: RoundedRectangle(cornerRadius: tileSize * 0.27, style: .continuous))
                .accessibilityHidden(true)
        } else if let icon = BundledIcon.available(node.image) {
            // Level 6: a built-in icon (the 5-hour limit glyph).
            icon.image
                .resizable()
                .scaledToFit()
                .frame(width: node.small == true ? smallIconSize : iconSize, height: node.small == true ? smallIconSize : iconSize)
                .foregroundStyle(colour(bound))
                .accessibilityLabel(node.label)
        } else if node.small == true {
            // Level 9: beside footnote text.
            Image(systemName: name)
                .font(.footnote)
                .foregroundStyle(colour(bound))
                .accessibilityLabel(node.label)
        } else {
            Image(systemName: name)
                .foregroundStyle(colour(bound))
                .accessibilityLabel(node.label)
        }
    }
}

struct PlaceholderView: View {
    let type: String

    var body: some View {
        Label(String(localized: "“\(type)” needs a newer app", bundle: .module), systemImage: "square.dashed")
            .font(.footnote)
            .foregroundStyle(Theme.secondaryLabel)
            .padding(Theme.Spacing.related)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4]))
                .foregroundStyle(Theme.separator))
    }
}
