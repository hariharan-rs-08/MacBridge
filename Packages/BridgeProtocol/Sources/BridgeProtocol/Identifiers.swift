import Foundation

/// A string identifier with its own type, so an operation can't be passed where
/// a permission is expected (docs 4.1). Encoded as a plain JSON string.
public protocol StringIdentifier: RawRepresentable, Codable, Hashable, Sendable,
    ExpressibleByStringLiteral, CustomStringConvertible where RawValue == String {
    init(rawValue: String)
}

extension StringIdentifier {
    public init(stringLiteral value: String) { self.init(rawValue: value) }
    public var description: String { rawValue }

    public init(from decoder: Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// What the companion can call: "session.hello", "metrics.subscribe".
public struct OperationID: StringIdentifier {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

/// What the Mac user grants: "system.metrics.read", "media.control".
public struct PermissionID: StringIdentifier {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

/// A metric stream: "cpu.total", "net.en0.rx".
public struct MetricID: StringIdentifier {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

/// A widget kind in the agent's catalog: "cpu.gauge".
public struct WidgetKind: StringIdentifier {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

/// Protocol and renderer versions this build speaks (docs 4.16, ADR-020).
public enum ProtocolVersion {
    public static let current = 1
    public static let supported: ClosedRange<Int> = 1...1
    public static let rendererLevel = 1
}
