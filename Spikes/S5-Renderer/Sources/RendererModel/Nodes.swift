import Foundation

/// One element of an agent-defined widget (renderer level 1, ADR-020).
///
/// Wire shape: a JSON object tagged by `type`, with the case's fields beside it:
/// `{"type":"gauge","label":"CPU","bind":{"metric":"cpu.total"},"range":[0,100]}`.
/// An unknown `type` decodes to `.unknown` and is drawn as a placeholder, so a
/// newer agent never breaks an older companion.
public enum UINode: Sendable, Equatable {
    case stack(StackNode)
    case grid(GridNode)
    case text(TextNode)
    case value(ValueNode)
    case gauge(GaugeNode)
    case chart(ChartNode)
    case button(ButtonNode)
    case slider(SliderNode)
    case toggle(ToggleNode)
    case unknown(type: String)

    public var typeName: String {
        switch self {
        case .stack: "stack"
        case .grid: "grid"
        case .text: "text"
        case .value: "value"
        case .gauge: "gauge"
        case .chart: "chart"
        case .button: "button"
        case .slider: "slider"
        case .toggle: "toggle"
        case let .unknown(type): type
        }
    }

    public var children: [UINode] {
        switch self {
        case let .stack(node): node.children
        case let .grid(node): node.children
        default: []
        }
    }

    /// The primitives this renderer level draws.
    public static let level1Types: Set<String> = [
        "stack", "grid", "text", "value", "gauge", "chart", "button", "slider", "toggle",
    ]
}

extension UINode: Codable {
    private enum TypeKey: String, CodingKey { case type }

    public init(from decoder: Decoder) throws {
        let type = try decoder.container(keyedBy: TypeKey.self).decode(String.self, forKey: .type)
        switch type {
        case "stack": self = .stack(try StackNode(from: decoder))
        case "grid": self = .grid(try GridNode(from: decoder))
        case "text": self = .text(try TextNode(from: decoder))
        case "value": self = .value(try ValueNode(from: decoder))
        case "gauge": self = .gauge(try GaugeNode(from: decoder))
        case "chart": self = .chart(try ChartNode(from: decoder))
        case "button": self = .button(try ButtonNode(from: decoder))
        case "slider": self = .slider(try SliderNode(from: decoder))
        case "toggle": self = .toggle(try ToggleNode(from: decoder))
        default: self = .unknown(type: type)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: TypeKey.self)
        try container.encode(typeName, forKey: .type)
        switch self {
        case let .stack(node): try node.encode(to: encoder)
        case let .grid(node): try node.encode(to: encoder)
        case let .text(node): try node.encode(to: encoder)
        case let .value(node): try node.encode(to: encoder)
        case let .gauge(node): try node.encode(to: encoder)
        case let .chart(node): try node.encode(to: encoder)
        case let .button(node): try node.encode(to: encoder)
        case let .slider(node): try node.encode(to: encoder)
        case let .toggle(node): try node.encode(to: encoder)
        case .unknown: break
        }
    }
}

// MARK: - Layout

public struct StackNode: Codable, Sendable, Equatable {
    public var axis: Axis
    public var spacing: Spacing?
    public var children: [UINode]
}

public struct GridNode: Codable, Sendable, Equatable {
    public var columns: Int
    public var children: [UINode]
}

// MARK: - Display

public struct TextNode: Codable, Sendable, Equatable {
    public var text: String
    public var style: TextStyle?
}

public struct ValueNode: Codable, Sendable, Equatable {
    public var label: String?
    public var bind: DataBinding
    public var format: ValueFormat
    public var thresholds: [Threshold]?
}

public struct GaugeNode: Codable, Sendable, Equatable {
    public var label: String
    public var bind: DataBinding
    public var range: [Double]          // [min, max]
    public var format: ValueFormat?
    public var thresholds: [Threshold]?
}

public struct ChartNode: Codable, Sendable, Equatable {
    public var label: String
    public var bind: DataBinding
    public var kind: ChartKind?
    public var windowSeconds: Int?
    public var range: [Double]?
    public var format: ValueFormat?
}

// MARK: - Input

public struct ButtonNode: Codable, Sendable, Equatable {
    public var label: String           // also the accessibility label
    public var symbol: String?         // SF Symbol name; no remote images
    public var iconOnly: Bool?
    public var action: ActionRef
}

public struct SliderNode: Codable, Sendable, Equatable {
    public var label: String
    public var bind: DataBinding
    public var range: [Double]
    public var step: Double?
    public var format: ValueFormat?
    public var action: ActionRef
}

public struct ToggleNode: Codable, Sendable, Equatable {
    public var label: String
    public var bind: DataBinding
    public var action: ActionRef
}

// MARK: - Values

/// Where a primitive reads its value: a metric stream or agent state.
public enum DataBinding: Sendable, Equatable, Hashable, Codable {
    case metric(String)     // "cpu.total", from metrics.subscribe
    case state(String)      // "audio.volume", from state.subscribe

    private enum Keys: String, CodingKey { case metric, state }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        if let metric = try container.decodeIfPresent(String.self, forKey: .metric) {
            self = .metric(metric)
        } else if let state = try container.decodeIfPresent(String.self, forKey: .state) {
            self = .state(state)
        } else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath, debugDescription: "binding needs \"metric\" or \"state\""
            ))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        switch self {
        case let .metric(id): try container.encode(id, forKey: .metric)
        case let .state(path): try container.encode(path, forKey: .state)
        }
    }

    public var id: String {
        switch self {
        case let .metric(id), let .state(id): id
        }
    }
}

/// An operation call. A parameter value of `"$value"` is replaced by the
/// control's current value (slider position, toggle state).
public struct ActionRef: Codable, Sendable, Equatable {
    public var op: String
    public var params: [String: ParamValue]?

    public init(op: String, params: [String: ParamValue]? = nil) {
        self.op = op
        self.params = params
    }
}

public enum ParamValue: Sendable, Equatable, Codable, CustomStringConvertible {
    case string(String)
    case number(Double)
    case bool(Bool)

    public static let controlValue = ParamValue.string("$value")

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else { self = .string(try container.decode(String.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .bool(value): try container.encode(value)
        }
    }

    public var description: String {
        switch self {
        case let .string(value): "\"\(value)\""
        case let .number(value): value.rounded() == value ? String(Int(value)) : String(value)
        case let .bool(value): String(value)
        }
    }
}

public struct Threshold: Codable, Sendable, Equatable {
    public var atLeast: Double
    public var level: ThresholdLevel
}

// MARK: - Tolerant enums
// Unknown values from a newer agent fall back to a safe default instead of
// failing the whole widget.

private func decodeTolerant<T: RawRepresentable>(_ decoder: Decoder, fallback: T) throws -> T where T.RawValue == String {
    T(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? fallback
}

public enum Axis: String, Codable, Sendable {
    case vertical, horizontal
    public init(from decoder: Decoder) throws { self = try decodeTolerant(decoder, fallback: .vertical) }
}

public enum Spacing: String, Codable, Sendable {
    case small, medium, large
    public init(from decoder: Decoder) throws { self = try decodeTolerant(decoder, fallback: .medium) }
}

public enum TextStyle: String, Codable, Sendable {
    case title, headline, body, caption, footnote
    public init(from decoder: Decoder) throws { self = try decodeTolerant(decoder, fallback: .body) }
}

public enum ValueFormat: String, Codable, Sendable {
    case number, percent, bytes, bytesPerSecond, celsius, duration
    public init(from decoder: Decoder) throws { self = try decodeTolerant(decoder, fallback: .number) }
}

public enum ChartKind: String, Codable, Sendable {
    case line, area, bar
    public init(from decoder: Decoder) throws { self = try decodeTolerant(decoder, fallback: .line) }
}

public enum ThresholdLevel: String, Codable, Sendable {
    case normal, warning, critical
    public init(from decoder: Decoder) throws { self = try decodeTolerant(decoder, fallback: .normal) }
}
