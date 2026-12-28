import BridgeDesign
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
        case .storage:
            Int64(max(0, value)).formatted(.byteCount(style: .decimal, spellsOutZero: false))
        case .bytesPerSecond:
            Int64(max(0, value)).formatted(.byteCount(style: .decimal, spellsOutZero: false)) + "/s"
        case .celsius:
            Measurement(value: value, unit: UnitTemperature.celsius)
                .formatted(.measurement(width: .abbreviated, numberFormatStyle: .number.precision(.fractionLength(0))))
        case .duration:
            Duration.seconds(value).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
        }
    }

    /// The level `value` reaches. Of the "at least" thresholds it meets, the
    /// highest bound wins; of the "below" ones, the lowest; if both kinds
    /// match, the more severe. A threshold's `configKey` replaces its bound
    /// with that option's number (level 2).
    static func level(_ value: Double, _ thresholds: [Threshold]?, configuration: [String: ParamValue] = [:]) -> ThresholdLevel {
        var above: (level: ThresholdLevel, bound: Double)?
        var below: (level: ThresholdLevel, bound: Double)?
        for threshold in thresholds ?? [] {
            let configured = threshold.configKey.flatMap { configuration[$0]?.numberValue }
            guard threshold.matches(value, bound: configured) else { continue }
            if let stored = threshold.below {
                let bound = configured ?? stored
                if below.map({ bound < $0.bound }) ?? true { below = (threshold.level, bound) }
            } else {
                let bound = configured ?? threshold.atLeast
                if above.map({ bound > $0.bound }) ?? true { above = (threshold.level, bound) }
            }
        }
        return [above?.level, below?.level].compactMap { $0 }.max { $0.severity < $1.severity } ?? .normal
    }
}

extension ThresholdLevel {
    /// Text and icons: the only colours a definition can ask for are named
    /// levels, never raw colours. Always shown with `symbol` and `word` (D1).
    var color: Color {
        switch self {
        case .normal: Theme.normal
        case .warning: Theme.warning
        case .critical: Theme.critical
        }
    }

    /// Bars, rings and dots.
    var fill: Color {
        switch self {
        case .normal: Theme.normalFill
        case .warning: Theme.warningFill
        case .critical: Theme.criticalFill
        }
    }

    /// A tick for normal, a triangle otherwise.
    var symbol: String {
        switch self {
        case .normal: "checkmark"
        case .warning, .critical: "exclamationmark.triangle"
        }
    }

    var word: String {
        switch self {
        case .normal: String(localized: "Normal", bundle: .module)
        case .warning: String(localized: "Warning", bundle: .module)
        case .critical: String(localized: "Critical", bundle: .module)
        }
    }

    /// For picking the worse of two levels.
    var severity: Int {
        switch self {
        case .normal: 0
        case .warning: 1
        case .critical: 2
        }
    }

    var spoken: String {
        switch self {
        case .normal: ""
        case .warning: ", warning"
        case .critical: ", critical"
        }
    }

    /// Level words macOS and the agent report (memory pressure, thermal
    /// state, test results); nil for other text (a branch, "Booted").
    static func from(text: String) -> ThresholdLevel? {
        switch text.lowercased() {
        case "normal", "nominal", "passed", "succeeded", "ok": .normal
        case "warning", "warn", "fair", "serious": .warning
        case "critical", "failed": .critical
        default: nil
        }
    }
}

extension Formatting {
    /// Splits "42%" into ("42", "%") and "4.2 MB/s" into ("4.2", " MB/s"),
    /// so the unit can be drawn smaller than the number (D3). Text that
    /// doesn't start with a number stays whole.
    static func split(_ text: String) -> (number: String, unit: String) {
        let numeric = Set("0123456789.,\u{00A0}\u{202F}'-\u{2212}+")
        var end = text.startIndex
        var sawDigit = false
        for index in text.indices {
            let character = text[index]
            guard numeric.contains(character) || (character == " " && !sawDigit) else { break }
            if character.isNumber { sawDigit = true }
            end = text.index(after: index)
        }
        guard sawDigit else { return (text, "") }
        // Keep a trailing space with the unit (" MB/s").
        var number = String(text[..<end])
        var unit = String(text[end...])
        while let last = number.last, last == "\u{00A0}" || last == "\u{202F}" || last == " " {
            number.removeLast()
            unit = String(last) + unit
        }
        return (number, unit)
    }

    /// "Last minute", "Last 5 minutes" under a chart.
    static func window(_ seconds: Int) -> String {
        if seconds >= 120, seconds % 60 == 0 { return String(localized: "Last \(seconds / 60) minutes", bundle: .module) }
        if seconds == 60 { return String(localized: "Last minute", bundle: .module) }
        return String(localized: "Last \(seconds) seconds", bundle: .module)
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
        case .display: .largeTitle.weight(.heavy)
        case .subheadline: .subheadline.weight(.medium)
        }
    }
}

extension ThresholdLevel {
    /// A level word from data ("normal", "warning", "critical").
    @MainActor static func bound(_ binding: DataBinding?, _ source: any WidgetDataSource, row: Row?) -> ThresholdLevel? {
        guard let binding, let text = currentText(binding, source, row: row) else { return nil }
        return ThresholdLevel(rawValue: text.lowercased()) ?? from(text: text)
    }
}
