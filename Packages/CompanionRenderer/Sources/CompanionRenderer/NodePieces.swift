import BridgeDesign
import BridgeProtocol
import SwiftUI

/// One number at Title size with its unit smaller (D3).
struct PrimaryNumber: View {
    let text: String
    var font: Font = .title.weight(.bold)

    var body: some View {
        let parts = Formatting.split(text)
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(parts.number).font(font)
            if !parts.unit.isEmpty {
                Text(parts.unit).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondaryLabel)
            }
        }
        .monospacedDigit()
        .foregroundStyle(Theme.label)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

/// A threshold as the design shows it: tick or triangle, word, colour.
struct ThresholdLabel: View {
    let level: ThresholdLevel
    /// Replaces the level's word ("Pressure: Normal", "Passed").
    var text: String? = nil
    var font: Font = .footnote.weight(.semibold)

    var body: some View {
        Label {
            Text(text ?? level.word)
        } icon: {
            Image(systemName: level.symbol).fontWeight(.bold)
        }
        .labelStyle(TightLabelStyle())
        .font(font)
        .foregroundStyle(level.color)
    }
}

struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Theme.Spacing.tight) {
            configuration.icon
            configuration.title
        }
    }
}

/// A linear bar: tertiary track, coloured fill.
struct Bar: View {
    let fraction: Double
    let colour: Color
    @ScaledMetric(relativeTo: .footnote) private var height: CGFloat = 8

    var body: some View {
        Capsule()
            .fill(Theme.tertiaryFill)
            .frame(height: height)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(colour)
                        .frame(width: max(height, proxy.size.width * min(max(fraction, 0), 1)))
                }
            }
            .accessibilityHidden(true)
    }
}
