import Foundation

/// The body a companion sends for a widget's action: the action's resolved
/// parameters as a flat JSON object. The agent decodes it with the
/// operation's own request type, so the companion needs no per-operation
/// code (ADR-020, thin companion).
public struct ActionParams: BridgeBody {
    public var values: [String: ParamValue]

    public init(_ values: [String: ParamValue]) {
        self.values = values
    }

    public init(from decoder: Decoder) throws {
        values = try decoder.singleValueContainer().decode([String: ParamValue].self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(values)
    }
}
