import Foundation
import BridgeProtocol
import SwiftUI

/// Formatting is the companion's job (docs 4.14): the agent sends raw values,
/// and the companion formats them for the user's locale.
enum Formatting {
    static func string(_ value: Double, _ format: ValueFormat) -> String {
        switch format {
        case .number:
            value.formatted(.number.precision(.fractionLength(0...1)))
        case .percent:
            (value / 100).formatted(.percent.precision(.fractionLength(0)))
        case .bytes:
            Int64(max(0, value)).formatted(.byteCount(style: .memory, spellsOutZero: false))
        case .bytesPerSecond:
            Int64(max(0, value)).formatted(.byteCount(style: .decimal, spellsOutZero: false)) + "/s"
        case .celsius:
            Measurement(value: value, unit: UnitTemperature.celsius)
                .formatted(.measurement(width: .abbreviated, numberFormatStyle: .number.precision(.fractionLength(0))))
        case .duration:
            Duration.seconds(value).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
        }
    }

    static func level(_ value: Double, _ thresholds: [Threshold]?) -> ThresholdLevel {
        (thresholds ?? []).filter { value >= $0.atLeast }.max { $0.atLeast < $1.atLeast }?.level ?? .normal
    }
}

extension ThresholdLevel {
    /// The only colours a definition can ask for: named levels, never raw colours.
    var color: Color {
        switch self {
        case .normal: .green
        case .warning: .orange
        case .critical: .red
        }
    }

    var spoken: String {
        switch self {
        case .normal: ""
        case .warning: ", warning"
        case .critical: ", critical"
        }
    }
}

extension Spacing {
    var points: CGFloat {
        switch self {
        case .small: 6
        case .medium: 12
        case .large: 20
        }
    }
}

extension TextStyle {
    var font: Font {
        switch self {
        case .title: .title2.bold()
        case .headline: .headline
        case .body: .body
        case .caption: .caption
        case .footnote: .footnote
        }
    }
}
