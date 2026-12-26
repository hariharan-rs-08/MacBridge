import Foundation

/// A setting people can change for one placed widget (renderer level 2).
///
/// The options sheet on the iPhone is built only from these three kinds, so a
/// new widget needs no iPhone update. A chosen value is stored in the
/// widget's `DashboardWidget.configuration` under `key`; the widget's nodes
/// read it through `"$config.<key>"` inside binding names, texts and action
/// parameters, through `Threshold.configKey`, and through `StackNode.when`.
public struct WidgetOption: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case picker, toggle, slider
        public init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .toggle
        }
    }

    public var key: String
    public var kind: Kind
    public var title: String
    public var defaultValue: ParamValue
    /// Picker: fixed choices.
    public var choices: [OptionChoice]?
    /// Picker: choices from agent state, rows with `id` and `label` (`{"state": "disk.volumes"}`).
    public var choicesFrom: DataBinding?
    /// Slider: lower and upper bound, and the step.
    public var range: [Double]?
    public var step: Double?
    /// Slider: how the value is shown ("50 GB").
    public var format: ValueFormat?
    /// Slider: a sentence with `{value}` where the number goes
    /// ("Warn when free space is under {value}").
    public var sentence: String?

    public var id: String { key }

    public init(key: String, kind: Kind, title: String, defaultValue: ParamValue, choices: [OptionChoice]? = nil,
                choicesFrom: DataBinding? = nil, range: [Double]? = nil, step: Double? = nil,
                format: ValueFormat? = nil, sentence: String? = nil) {
        self.key = key
        self.kind = kind
        self.title = title
        self.defaultValue = defaultValue
        self.choices = choices
        self.choicesFrom = choicesFrom
        self.range = range
        self.step = step
        self.format = format
        self.sentence = sentence
    }

    public static func picker(_ key: String, _ title: String, default value: String,
                              choices: [OptionChoice]? = nil, from binding: DataBinding? = nil) -> WidgetOption {
        WidgetOption(key: key, kind: .picker, title: title, defaultValue: .string(value), choices: choices, choicesFrom: binding)
    }

    public static func toggle(_ key: String, _ title: String, default value: Bool) -> WidgetOption {
        WidgetOption(key: key, kind: .toggle, title: title, defaultValue: .bool(value))
    }

    public static func slider(_ key: String, _ title: String, default value: Double, range: ClosedRange<Double>,
                              step: Double, format: ValueFormat? = nil, sentence: String? = nil) -> WidgetOption {
        WidgetOption(key: key, kind: .slider, title: title, defaultValue: .number(value),
                     range: [range.lowerBound, range.upperBound], step: step, format: format, sentence: sentence)
    }
}

public struct OptionChoice: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var label: String
    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }
}

/// `StackNode.when`: draw the stack only when option `key` has `equals`.
public struct ConfigCondition: Codable, Sendable, Equatable {
    public var key: String
    public var equals: ParamValue
    public init(key: String, equals: ParamValue) {
        self.key = key
        self.equals = equals
    }
}

/// `ListNode.pinned`: the row whose `field` equals the value of `state`.
public struct RowMatch: Codable, Sendable, Equatable {
    public var field: String
    public var equalsState: String
    public init(field: String, equalsState: String) {
        self.field = field
        self.equalsState = equalsState
    }
}

extension WidgetDefinition {
    /// Option values for one placed widget: stored values, then defaults.
    public func resolvedConfiguration(_ stored: [String: ParamValue]) -> [String: ParamValue] {
        var values: [String: ParamValue] = [:]
        for option in options ?? [] { values[option.key] = stored[option.key] ?? option.defaultValue }
        return values
    }
}

extension String {
    /// Replaces each `$config.<key>` with the option's value.
    public func substitutingConfig(_ configuration: [String: ParamValue]) -> String {
        guard contains("$config.") else { return self }
        var result = self
        for (key, value) in configuration.sorted(by: { $0.key.count > $1.key.count }) {
            let text: String = switch value {
            case let .string(s): s
            case let .number(n): n.rounded() == n ? String(Int(n)) : String(n)
            case let .bool(b): b ? "true" : "false"
            }
            result = result.replacingOccurrences(of: "$config.\(key)", with: text)
        }
        return result
    }
}
