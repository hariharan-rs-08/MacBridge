import Foundation

extension OperationID {
    public static let metricsSubscribe: OperationID = "metrics.subscribe"
    public static let metricsSnapshot: OperationID = "metrics.snapshot"
}

extension PermissionID {
    public static let metricsRead: PermissionID = "system.metrics.read"
}

/// Groups sampled together (docs 4.9). Unknown values from a newer companion
/// decode to `.unknown` and are ignored by the agent.
public enum MetricGroup: String, Codable, Sendable, Hashable, CaseIterable {
    case cpu, memory, disk, network, power, thermal
    case unknown

    public init(from decoder: Decoder) throws {
        self = MetricGroup(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }

    public static var known: [MetricGroup] { allCases.filter { $0 != .unknown } }

    /// The group a metric ID belongs to, by its prefix ("net.rx" → network).
    public init?(metricID: String) {
        switch metricID.split(separator: ".").first {
        case "cpu": self = .cpu
        case "memory": self = .memory
        case "net": self = .network
        case "disk": self = .disk
        case "power": self = .power
        case "thermal": self = .thermal
        default: return nil
        }
    }
}

/// Sampling rates (docs 4.9).
public enum SamplingProfile: String, Codable, Sendable, Hashable {
    case lowPower, balanced, highDetail

    public init(from decoder: Decoder) throws {
        self = SamplingProfile(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .balanced
    }

    /// Seconds between samples for a group.
    public func interval(for group: MetricGroup) -> TimeInterval {
        switch (self, group) {
        case (.lowPower, .disk): 60
        case (.balanced, .disk): 30
        case (.highDetail, .disk): 10
        case (.lowPower, .power), (.lowPower, .thermal): 60
        case (.balanced, .power), (.balanced, .thermal): 30
        case (.highDetail, .power), (.highDetail, .thermal): 10
        case (.lowPower, _): 5
        case (.balanced, _): 2
        case (.highDetail, _): 1
        }
    }
}

public struct MetricsSubscription: BridgeBody {
    public var groups: [MetricGroup]
    public var profile: SamplingProfile

    public init(groups: [MetricGroup], profile: SamplingProfile = .balanced) {
        self.groups = groups
        self.profile = profile
    }
}

/// The unit is part of the reading's type (docs 4.3).
public enum MetricReading: Codable, Sendable, Equatable {
    case percent(Double)
    case bytes(UInt64)
    case bytesPerSecond(Double)
    case celsius(Double)
    case level(String)
    case count(Int)

    private enum Keys: String, CodingKey { case percent, bytes, bytesPerSecond, celsius, level, count }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if let v = try c.decodeIfPresent(Double.self, forKey: .percent) { self = .percent(v) }
        else if let v = try c.decodeIfPresent(UInt64.self, forKey: .bytes) { self = .bytes(v) }
        else if let v = try c.decodeIfPresent(Double.self, forKey: .bytesPerSecond) { self = .bytesPerSecond(v) }
        else if let v = try c.decodeIfPresent(Double.self, forKey: .celsius) { self = .celsius(v) }
        else if let v = try c.decodeIfPresent(String.self, forKey: .level) { self = .level(v) }
        else if let v = try c.decodeIfPresent(Int.self, forKey: .count) { self = .count(v) }
        else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown reading")) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case let .percent(v): try c.encode(v, forKey: .percent)
        case let .bytes(v): try c.encode(v, forKey: .bytes)
        case let .bytesPerSecond(v): try c.encode(v, forKey: .bytesPerSecond)
        case let .celsius(v): try c.encode(v, forKey: .celsius)
        case let .level(v): try c.encode(v, forKey: .level)
        case let .count(v): try c.encode(v, forKey: .count)
        }
    }

    /// The number a widget draws.
    public var number: Double? {
        switch self {
        case let .percent(v), let .bytesPerSecond(v), let .celsius(v): v
        case let .bytes(v): Double(v)
        case let .count(v): Double(v)
        case .level: nil
        }
    }
}

public struct MetricValue: Codable, Sendable, Equatable {
    public var id: String                  // "cpu.total", "net.en0.rx"
    public var value: MetricReading?       // nil unless availability is available
    public var availability: Availability
    public var source: String              // "host_processor_info", "IFMIB_IFDATA"

    public init(id: String, value: MetricReading?, availability: Availability = .available, source: String) {
        self.id = id
        self.value = value
        self.availability = availability
        self.source = source
    }
}

public struct MetricsSnapshot: BridgeBody {
    public var capturedAt: Date            // agent clock
    public var values: [MetricValue]
    /// When each group (`MetricGroup.rawValue`) was last read. A snapshot
    /// holds every group's newest values, so most of them aren't new: a chart
    /// adds a point only when its group's time changed. Nil from older agents.
    public var sampledAt: [String: Date]?

    public init(capturedAt: Date, values: [MetricValue], sampledAt: [String: Date]? = nil) {
        self.capturedAt = capturedAt
        self.values = values
        self.sampledAt = sampledAt
    }

    /// When the metric was read (`capturedAt` from older agents).
    public func time(of metric: String) -> Date {
        MetricGroup(metricID: metric).flatMap { sampledAt?[$0.rawValue] } ?? capturedAt
    }
}
