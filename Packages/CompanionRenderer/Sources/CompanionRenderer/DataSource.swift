import BridgeProtocol
import Foundation

/// What the renderer reads and calls: backed by metrics.subscribe,
/// state.subscribe and the session's requests in the app. Implementations
/// should be `@Observable` so widgets refresh when values change.
@MainActor
public protocol WidgetDataSource: AnyObject {
    func sample(for metric: String) -> MetricSample?
    func state(for path: String) -> StateValue?
    /// Rows for a `list` (`{"collection": …}`).
    func collection(for id: String) -> [Row]
    func isAvailable(_ operation: String) -> Bool
    /// True while an action for this operation waits for the Mac's answer
    /// (the control shows it as pending, S5 finding 7).
    func isPending(_ operation: String) -> Bool
    /// Where the newest action for this operation on this row stands
    /// (`rowID` is the row's `id` field, nil outside lists). The tapped row
    /// shows it in place of its button (design S14).
    func actionState(_ operation: String, rowID: String?) -> ActionState
    /// `controlValue` replaces `"$value"`; `row` supplies `"$item.<field>"`.
    func perform(_ action: ActionRef, controlValue: ParamValue?, row: Row?)
    /// The picture `op` returns for this id (an album cover, level 3); nil
    /// when there is none or it can't be fetched.
    func artwork(op: String, id: String) async -> Data?
    /// A card came on screen: fetch the state it shows now (Now Playing's
    /// song) instead of waiting for the Mac's next update.
    func refreshState(for node: UINode)
}

extension WidgetDataSource {
    public func collection(for id: String) -> [Row] { [] }
    public func artwork(op: String, id: String) async -> Data? { nil }
    public func refreshState(for node: UINode) {}
    public func isPending(_ operation: String) -> Bool { false }
    public func actionState(_ operation: String, rowID: String?) -> ActionState { .idle }
}

/// One action as its row shows it: sending (a spinner in place of the
/// button), done (a tick for 2 s), failed (until the next action).
public enum ActionState: Sendable, Equatable {
    case idle, sending, done, failed
}

public struct MetricSample: Sendable, Equatable {
    public var value: Double
    public var history: [Double]       // oldest first
    /// Agent time of the value, for "Updated N s ago" (docs 4.11).
    public var at: Date?

    public init(value: Double, history: [Double], at: Date? = nil) {
        self.value = value
        self.history = history
        self.at = at
    }
}

public enum StateValue: Sendable, Equatable {
    case number(Double)
    case bool(Bool)
    case text(String)
    case rows([Row])

    public var number: Double? { if case let .number(v) = self { v } else { nil } }
    public var bool: Bool? { if case let .bool(v) = self { v } else { nil } }
    public var text: String? {
        switch self {
        case let .text(v): v
        case let .number(v): v.formatted()
        case let .bool(v): v ? "On" : "Off"
        case .rows: nil
        }
    }
    public var rows: [Row]? { if case let .rows(v) = self { v } else { nil } }
}

/// One row of a collection or picker options: named fields.
public struct Row: Sendable, Equatable, Identifiable {
    public var fields: [String: ParamValue]
    public init(_ fields: [String: ParamValue]) { self.fields = fields }

    public var id: String { fields["id"].map(\.description) ?? UUID().uuidString }
    /// The `id` field as plain text (no quotes), or nil when the row has
    /// none. Stable across updates, so it keys per-row action states.
    public var stableID: String? {
        switch fields["id"] {
        case let .string(text): text
        case let value?: value.description
        case nil: nil
        }
    }
    public subscript(field: String) -> ParamValue? { fields[field] }
}

extension ActionRef {
    /// Parameters with `"$value"` and `"$item.<field>"` replaced.
    public func resolvedParams(controlValue: ParamValue?, row: Row? = nil) -> [String: ParamValue] {
        (params ?? [:]).mapValues { value in
            if value == .controlValue { return controlValue ?? value }
            if let field = value.itemField, let replacement = row?[field] { return replacement }
            return value
        }
    }
}
