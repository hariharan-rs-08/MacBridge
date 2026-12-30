import BridgeDesign
import BridgeProtocol
import SwiftUI

// Level 8 row parts (V15): tone colours, a symbol inside a row's text, and
// the spinner before "Restarting…".

extension Tone {
    /// The colour a bound tone word asks for; nil when there is none.
    @MainActor
    static func colour(_ binding: DataBinding?, _ source: any WidgetDataSource, row: Row?) -> Color? {
        guard let binding, let text = currentText(binding, source, row: row),
              let tone = Tone(rawValue: text.lowercased()) else { return nil }
        return tone.colour
    }

    var colour: Color {
        switch self {
        case .label: Theme.label
        case .secondary: Theme.secondaryLabel
        case .normal: ThresholdLevel.normal.color
        case .warning: ThresholdLevel.warning.color
        case .critical: ThresholdLevel.critical.color
        }
    }
}

extension InlineSymbol {
    /// The bound symbol name when it is one, else nil (nothing drawn).
    @MainActor
    func name(_ source: any WidgetDataSource, row: Row?) -> String? {
        guard let text = currentText(bind, source, row: row), SymbolView.isSymbolName(text) else { return nil }
        return text
    }

    /// What VoiceOver adds for it ("reachable on the network"), or "".
    @MainActor
    func spokenText(_ source: any WidgetDataSource, row: Row?) -> String {
        guard let spoken, let text = currentText(spoken, source, row: row), !text.isEmpty else { return "" }
        return text
    }
}

/// A row's text with its symbol before or after it, each in its own colour
/// (a battery before "64%", the globe after "my-app").
struct InlineSymbolText: View {
    let text: String
    let font: Font
    let colour: Color
    let inline: InlineSymbol?
    let source: any WidgetDataSource
    let row: Row?
    var busy = false
    @Environment(\.appColour) private var appColour

    var body: some View {
        let name = inline?.name(source, row: row)
        let symbolColour = Tone.colour(inline?.tone, source, row: row) ?? colour
        let second = inline?.text.flatMap { currentText($0, source, row: row) } ?? ""
        HStack(spacing: 4) {
            if busy {
                ProgressView().controlSize(.mini).tint(appColour.fill)
            }
            if let name, inline?.trailing != true {
                symbol(name, colour: symbolColour)
            }
            Text(text).font(font).monospacedDigit().foregroundStyle(colour).lineLimit(1)
            if !second.isEmpty {
                Text(second).font(font.weight(.semibold)).foregroundStyle(symbolColour).lineLimit(1)
            }
            if let name, inline?.trailing == true {
                symbol(name, colour: symbolColour)
            }
        }
    }

    private func symbol(_ name: String, colour: Color) -> some View {
        Image(systemName: name)
            .font(font)
            .imageScale(.small)
            .foregroundStyle(colour)
            .accessibilityHidden(true)
    }
}
