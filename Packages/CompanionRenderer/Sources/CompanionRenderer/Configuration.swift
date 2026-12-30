import BridgeProtocol
import Foundation

// Renderer level 2: a placed widget's options, applied to its nodes before
// they are drawn. Everything here is pure, so it is unit-tested directly.

extension ValidatedWidget {
    /// Option values for one placed widget: the stored value for each of the
    /// widget's options, else the option's default. Keys the widget doesn't
    /// offer are dropped.
    public func resolvedConfiguration(_ stored: [String: ParamValue]) -> [String: ParamValue] {
        var values: [String: ParamValue] = [:]
        for option in options { values[option.key] = stored[option.key] ?? option.defaultValue }
        return values
    }
}

extension ParamValue {
    /// The value as `$config.` substitution writes it ("50", "true", "Data").
    var configText: String {
        switch self {
        case let .string(text): text
        case let .number(number): number.rounded() == number && abs(number) < 1e15 ? String(Int(number)) : String(number)
        case let .bool(flag): flag ? "true" : "false"
        }
    }

    /// The value as a number, when it is one (or text that reads as one).
    var numberValue: Double? {
        switch self {
        case let .number(number): number
        case let .string(text): Double(text)
        case .bool: nil
        }
    }
}

extension ConfigCondition {
    /// True when the option has the value the stack asks for.
    func isMet(by configuration: [String: ParamValue]) -> Bool {
        guard let value = configuration[key] else { return false }
        return value == equals || value.configText == equals.configText
    }
}

extension UINode {
    /// The node with a placed widget's option values applied: every
    /// `$config.<key>` in binding names, texts, labels and action parameters
    /// is replaced, and stacks whose `when` the options don't meet are
    /// dropped (a hidden root becomes an empty stack). `Threshold.configKey`
    /// is read when drawing (`Formatting.level(_:_:configuration:)`).
    public func applyingConfig(_ configuration: [String: ParamValue]) -> UINode {
        ConfigApplier(configuration: configuration).apply(self)
            ?? .stack(StackNode(axis: .vertical, children: []))
    }
}

private struct ConfigApplier {
    let configuration: [String: ParamValue]

    /// Nil when the node is hidden by its `when`.
    func apply(_ node: UINode) -> UINode? {
        switch node {
        case var .stack(stack):
            if let when = stack.when, !when.isMet(by: configuration) { return nil }
            stack.children = stack.children.compactMap(apply)
            return .stack(stack)
        case var .grid(grid):
            grid.children = grid.children.compactMap(apply)
            return .grid(grid)
        case var .text(text):
            text.text = text.text.substitutingConfig(configuration)
            return .text(text)
        case var .value(value):
            value.label = value.label.map(string)
            value.bind = binding(value.bind)
            return .value(value)
        case var .gauge(gauge):
            gauge.label = string(gauge.label)
            gauge.bind = binding(gauge.bind)
            return .gauge(gauge)
        case var .chart(chart):
            chart.label = string(chart.label)
            chart.bind = binding(chart.bind)
            return .chart(chart)
        case var .button(button):
            button.label = string(button.label)
            button.progressLabel = button.progressLabel.map(string)
            button.action = action(button.action)
            return .button(button)
        case var .slider(slider):
            slider.label = string(slider.label)
            slider.bind = binding(slider.bind)
            slider.action = action(slider.action)
            return .slider(slider)
        case var .toggle(toggle):
            toggle.label = string(toggle.label)
            toggle.bind = binding(toggle.bind)
            toggle.action = action(toggle.action)
            return .toggle(toggle)
        case var .list(list):
            list.label = list.label.map(string)
            list.emptyText = list.emptyText.map(string)
            list.bind = binding(list.bind)
            list.row = apply(list.row) ?? .stack(StackNode(axis: .vertical, children: []))
            list.rowAction = list.rowAction.map(action)
            if var details = list.details {
                details.actions = details.actions.flatMap { apply($0) }
                list.details = details
            }
            if var pinned = list.pinned {
                pinned.equalsState = string(pinned.equalsState)
                list.pinned = pinned
            }
            return .list(list)
        case var .picker(picker):
            picker.label = string(picker.label)
            picker.bind = binding(picker.bind)
            picker.options = binding(picker.options)
            picker.action = action(picker.action)
            return .picker(picker)
        case var .progress(progress):
            progress.label = string(progress.label)
            progress.bind = binding(progress.bind)
            return .progress(progress)
        case var .badge(badge):
            badge.text = badge.text.map(string)
            badge.bind = badge.bind.map(binding)
            return .badge(badge)
        case var .symbol(symbol):
            symbol.label = string(symbol.label)
            symbol.bind = symbol.bind.map(binding)
            return .symbol(symbol)
        case var .artwork(artwork):
            artwork.label = string(artwork.label)
            artwork.bind = binding(artwork.bind)
            artwork.labelBind = artwork.labelBind.map(binding)
            return .artwork(artwork)
        case .unknown:
            return node
        }
    }

    private func string(_ text: String) -> String { text.substitutingConfig(configuration) }

    private func binding(_ binding: DataBinding) -> DataBinding {
        switch binding {
        case let .metric(id): .metric(string(id))
        case let .state(path): .state(string(path))
        case let .collection(id): .collection(string(id))
        case let .item(field): .item(string(field))
        }
    }

    private func action(_ action: ActionRef) -> ActionRef {
        var action = action
        action.failureText = action.failureText.map(string)
        action.params = action.params?.mapValues { value in
            guard case let .string(text) = value, text.contains("$config.") else { return value }
            // A parameter that is exactly one option keeps the option's type.
            if text.hasPrefix("$config."), let option = configuration[String(text.dropFirst(8))] { return option }
            return .string(string(text))
        }
        return action
    }
}

// MARK: - List rows

public enum ListRows {
    /// The rows a list shows when it can't show them all: the first `limit`
    /// rows in order, except that a pinned row past the limit takes the last
    /// place (the current output is always shown, design WOutput).
    /// - Parameters:
    ///   - pinnedField: the row field `RowMatch.field` names.
    ///   - pinnedValue: the value of `RowMatch.equalsState`, as text.
    public static func shown(_ rows: [Row], limit: Int, pinnedField: String?, pinnedValue: String?) -> [Row] {
        let limit = max(0, limit)
        guard rows.count > limit else { return rows }
        var shown = Array(rows.prefix(limit))
        guard limit > 0, let pinnedField, let pinnedValue,
              let pinned = rows.firstIndex(where: { $0[pinnedField]?.configText == pinnedValue }),
              pinned >= limit else { return shown }
        shown[limit - 1] = rows[pinned]
        return shown
    }

    /// True when `row` is the pinned (selected) one.
    static func isPinned(_ row: Row, field: String?, value: String?) -> Bool {
        guard let field, let value, !value.isEmpty else { return false }
        return row[field]?.configText == value
    }
}

extension ParamValue {
    /// A row field as a condition (`StackNode.whenItem`): true, a non-zero
    /// number or non-empty text.
    var isTruthy: Bool {
        switch self {
        case let .bool(flag): flag
        case let .number(number): number != 0
        case let .string(text): !text.isEmpty
        }
    }
}
