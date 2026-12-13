import Foundation
import RendererModel

/// What the renderer reads and calls. In the product this is backed by
/// metrics.subscribe / state.subscribe and the session's request API; the
/// spike uses a fake. Implementations should be `@Observable` so widgets
/// refresh when values change.
@MainActor
public protocol WidgetDataSource: AnyObject {
    func sample(for metric: String) -> MetricSample?
    func state(for path: String) -> StateValue?
    func isAvailable(_ operation: String) -> Bool
    /// `controlValue` replaces any `"$value"` parameter.
    func perform(_ action: ActionRef, controlValue: ParamValue?)
}

public struct MetricSample: Sendable, Equatable {
    public var value: Double
    public var history: [Double]       // oldest first

    public init(value: Double, history: [Double]) {
        self.value = value
        self.history = history
    }
}

public enum StateValue: Sendable, Equatable {
    case number(Double)
    case bool(Bool)

    public var number: Double? { if case let .number(v) = self { v } else { nil } }
    public var bool: Bool? { if case let .bool(v) = self { v } else { nil } }
}

extension ActionRef {
    /// Parameters with `"$value"` replaced by the control's value.
    public func resolvedParams(controlValue: ParamValue?) -> [String: ParamValue] {
        (params ?? [:]).mapValues { $0 == .controlValue ? (controlValue ?? $0) : $0 }
    }
}
