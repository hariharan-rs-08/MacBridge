import BridgeProtocol
import SwiftUI

// A status chip in the card's title row (BadgeNode.inTitleRow, level 3):
// Memory's pressure, Battery's "Plugged in". The badge reports its text and
// level up to the card; the card draws it at the trailing end of the title.

extension EnvironmentValues {
    /// Inside a card whose title row can show a status chip.
    @Entry var hasTitleRow = false
}

extension UINode {
    /// A badge meant for the card's title row.
    var isTitleRowBadge: Bool {
        if case let .badge(badge) = self, badge.inTitleRow == true { return true }
        return false
    }
}

/// The chip's resolved text and colour.
struct TitleBadge: Equatable, Sendable {
    let text: String
    let level: ThresholdLevel?
}

struct TitleBadgePreference: PreferenceKey {
    static let defaultValue: TitleBadge? = nil
    static func reduce(value: inout TitleBadge?, nextValue: () -> TitleBadge?) {
        value = value ?? nextValue()
    }
}

/// The chip at the end of the title row. On a narrow card a coloured
/// chip shrinks to its symbol; VoiceOver still reads the whole text.
struct TitleRowBadgeView: View {
    let badge: TitleBadge

    var body: some View {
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.text + (badge.level?.spoken ?? ""))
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
