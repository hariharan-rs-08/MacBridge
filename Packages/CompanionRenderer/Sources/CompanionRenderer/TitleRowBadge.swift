import BridgeProtocol
import SwiftUI

// The card's title row can carry data (level 3 and 4): a status chip at its
// trailing end (`BadgeNode.inTitleRow`: Memory's pressure, Battery's plug
// state) and, level 4, the leading symbol (`SymbolNode.inTitleRow`:
// Battery's level icon). The nodes report their resolved look up to the
// card through preferences; the card draws them in the title row.

extension EnvironmentValues {
    /// Inside a card whose title row can show a status chip.
    @Entry var hasTitleRow = false
    /// Inside a small card: chips shrink to a circle with their symbol.
    @Entry var isCompactCard = false
}

extension UINode {
    /// A badge or symbol meant for the card's title row.
    var isTitleRowItem: Bool {
        switch self {
        case let .badge(badge): badge.inTitleRow == true
        case let .symbol(symbol): symbol.inTitleRow == true
        default: false
        }
    }
}

/// The chip's resolved text, colour, symbol and look.
struct TitleBadge: Equatable, Sendable {
    let text: String
    let level: ThresholdLevel?
    var symbol: String? = nil
    var style: BadgeStyle = .plain
}

struct TitleBadgePreference: PreferenceKey {
    static let defaultValue: TitleBadge? = nil
    static func reduce(value: inout TitleBadge?, nextValue: () -> TitleBadge?) {
        value = value ?? nextValue()
    }
}

/// The title row's leading symbol, from data.
struct TitleSymbol: Equatable, Sendable {
    let name: String
    let colour: Color?
}

struct TitleSymbolPreference: PreferenceKey {
    static let defaultValue: TitleSymbol? = nil
    static func reduce(value: inout TitleSymbol?, nextValue: () -> TitleSymbol?) {
        value = value ?? nextValue()
    }
}

/// The chip at the end of the title row. A plain coloured chip shrinks to
/// its symbol when the row is too narrow; a filled chip is a circle with its
/// symbol on a small card. VoiceOver reads the whole text either way.
struct TitleRowBadgeView: View {
    let badge: TitleBadge
    var compact = false

    var body: some View {
        Group {
            if badge.style != .plain {
                FilledBadge(badge: badge, wide: false, compact: compact)
            } else {
                ViewThatFits(in: .horizontal) {
                    full
                    if let level = badge.level {
                        Image(systemName: level.symbol)
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(level.color)
                    } else {
                        full.truncationMode(.tail)
                    }
                }
                .lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.text + (badge.style == .plain ? (badge.level?.spoken ?? "") : ""))
    }

    @ViewBuilder
    private var full: some View {
        if let level = badge.level {
            ThresholdLabel(level: level, text: badge.text)
        } else {
            Text(badge.text)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.secondaryLabel)
        }
    }
}

/// A chip or banner filled with the level's colour, white text (Battery's
/// "Plugged in" and "Low power mode"). Compact: a circle with the symbol.
/// A banner is Liquid Glass tinted with the level's colour on iOS 26.
struct FilledBadge: View {
    let badge: TitleBadge
    /// A banner as wide as the card.
    let wide: Bool
    var compact = false
    @ScaledMetric(relativeTo: .caption) private var circle: CGFloat = 22

    private var fill: Color { badge.level?.fill ?? Theme.secondaryLabel }

    var body: some View {
        Group {
            if compact, !wide, let symbol = badge.symbol {
                Image(systemName: symbol)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: circle, height: circle)
                    .background(Circle().fill(fill))
            } else {
                HStack(spacing: 4) {
                    if let symbol = badge.symbol {
                        Image(systemName: symbol).font((wide ? Font.footnote : .caption2).weight(.bold))
                    }
                    Text(badge.text)
                }
                .font((wide ? Font.footnote : .caption).weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, wide ? 12 : 8)
                .padding(.vertical, wide ? 7 : 3)
                .frame(maxWidth: wide ? .infinity : nil)
                .modifier(BadgeBackground(fill: fill, glass: wide))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.text)
    }
}

/// A filled capsule, or for a banner tinted glass where available.
private struct BadgeBackground: ViewModifier {
    let fill: Color
    let glass: Bool

    func body(content: Content) -> some View {
        if glass, #available(iOS 26.0, macOS 26.0, *) {
            content.glassEffect(.regular.tint(fill), in: Capsule())
        } else {
            content.background(Capsule().fill(fill))
        }
    }
}

/// A large, heavy value with its unit at the same size (Battery's "51%").
struct DisplayNumber: View {
    let text: String
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 46

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .heavy))
            .monospacedDigit()
            .foregroundStyle(Theme.label)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .contentTransition(.numericText())
    }
}
