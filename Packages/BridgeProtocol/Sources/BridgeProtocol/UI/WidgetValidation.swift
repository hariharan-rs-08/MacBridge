import Foundation

/// Decoding and checking agent-defined widgets on the companion (docs 4.14,
/// ADR-020; promoted from spike S5). Limits from docs 4.14 / 6.15.
public struct RendererLimits: Sendable {
    public var maxDepth = 8
    public var maxNodes = 500
    public var maxStringLength = 200
    public var maxCatalogBytes = 262_144
    /// Checked on the raw bytes before decoding, so a hostile, deeply nested
    /// document can't exhaust the stack in the JSON decoder.
    public var maxRawNesting = 48
    public var maxGridColumns = 6
    public var maxChartWindowSeconds = 3600
    public var maxListRows = 100

    public static let standard = RendererLimits()
    public init() {}
}

public enum WidgetStatus: Sendable, Equatable {
    case ready(UINode)
    case fallback(UINode)                 // the definition needs a newer renderer
    case needsUpdate(minimumLevel: Int)   // newer renderer needed and no fallback
    case rejected(reason: String)
}

public struct ValidatedWidget: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var status: WidgetStatus
    /// Non-fatal: unknown primitives drawn as placeholders, operations the
    /// Mac doesn't offer (controls disabled).
    public var warnings: [String]
}

public struct CatalogReport: Sendable, Equatable {
    public var catalogVersion: Int?
    public var widgets: [ValidatedWidget]
    /// Set when the whole catalog is refused (`ui.definition_invalid`).
    public var catalogError: String?

    public init(catalogVersion: Int? = nil, widgets: [ValidatedWidget], catalogError: String?) {
        self.catalogVersion = catalogVersion
        self.widgets = widgets
        self.catalogError = catalogError
    }
}

public enum CatalogLoader {
    /// Decodes and validates a catalog for this renderer.
    /// - Parameters:
    ///   - availableOperations: the agent's capability list; nil skips that check.
    public static func load(
        _ data: Data,
        rendererLevel: Int,
        availableOperations: Set<String>? = nil,
        limits: RendererLimits = .standard
    ) -> CatalogReport {
        guard data.count <= limits.maxCatalogBytes else {
            return CatalogReport(widgets: [], catalogError: "catalog is \(data.count) bytes; limit \(limits.maxCatalogBytes)")
        }
        let nesting = rawNesting(data)
        guard nesting <= limits.maxRawNesting else {
            return CatalogReport(widgets: [], catalogError: "JSON nested \(nesting) levels; limit \(limits.maxRawNesting)")
        }
        let received: ReceivedCatalog
        do {
            received = try JSONDecoder().decode(ReceivedCatalog.self, from: data)
        } catch {
            return CatalogReport(widgets: [], catalogError: "not a widget catalog: \(error.localizedDescription)")
        }

        var seen = Set<String>()
        let widgets = received.widgets.enumerated().map { index, lossy -> ValidatedWidget in
            switch lossy.result {
            case let .failure(failure):
                let id = failure.id ?? "widget[\(index)]"
                return ValidatedWidget(id: id, title: id, status: .rejected(reason: failure.message), warnings: [])
            case let .success(definition):
                var widget = validate(definition, rendererLevel: rendererLevel, availableOperations: availableOperations, limits: limits)
                if !seen.insert(definition.id).inserted {
                    widget.status = .rejected(reason: "duplicate widget id \"\(definition.id)\"")
                }
                return widget
            }
        }
        return CatalogReport(catalogVersion: received.catalogVersion, widgets: widgets, catalogError: nil)
    }

    static func validate(
        _ definition: WidgetDefinition, rendererLevel: Int, availableOperations: Set<String>?, limits: RendererLimits
    ) -> ValidatedWidget {
        func rejected(_ reason: String) -> ValidatedWidget {
            ValidatedWidget(id: definition.id, title: definition.title, status: .rejected(reason: reason), warnings: [])
        }
        guard isIdentifier(definition.id), definition.id.count <= limits.maxStringLength else {
            return rejected("invalid widget id")
        }
        guard definition.title.count <= limits.maxStringLength else { return rejected("title longer than \(limits.maxStringLength)") }

        let shown: UINode
        let usingFallback: Bool
        if definition.minRendererLevel > rendererLevel {
            guard let fallback = definition.fallback else {
                return ValidatedWidget(id: definition.id, title: definition.title,
                                       status: .needsUpdate(minimumLevel: definition.minRendererLevel), warnings: [])
            }
            shown = fallback
            usingFallback = true
        } else {
            shown = definition.root
            usingFallback = false
        }

        var walker = Walker(limits: limits, availableOperations: availableOperations)
        do {
            try walker.walk(shown, depth: 1, path: usingFallback ? "fallback" : "root")
        } catch let error as Walker.Violation {
            return rejected(error.message)
        } catch {
            return rejected(String(describing: error))
        }
        return ValidatedWidget(
            id: definition.id, title: definition.title,
            status: usingFallback ? .fallback(shown) : .ready(shown),
            warnings: walker.warnings
        )
    }

    /// Deepest `{`/`[` nesting in the raw JSON, ignoring string contents.
    public static func rawNesting(_ data: Data) -> Int {
        var depth = 0, deepest = 0, inString = false, escaped = false
        for byte in data {
            if inString {
                if escaped { escaped = false }
                else if byte == 0x5C { escaped = true }
                else if byte == 0x22 { inString = false }
                continue
            }
            switch byte {
            case 0x22: inString = true
            case 0x7B, 0x5B: depth += 1; deepest = max(deepest, depth)
            case 0x7D, 0x5D: depth -= 1
            default: break
            }
        }
        return deepest
    }

    static func isIdentifier(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || "._-".contains($0) }
    }
}

private struct Walker {
    struct Violation: Error { let message: String }

    let limits: RendererLimits
    let availableOperations: Set<String>?
    var nodeCount = 0
    var warnings: [String] = []
    /// Inside a list's row: `{"item": …}` bindings and `$item.` parameters are allowed.
    var inRow = false

    mutating func walk(_ node: UINode, depth: Int, path: String) throws {
        nodeCount += 1
        guard nodeCount <= limits.maxNodes else { throw Violation(message: "more than \(limits.maxNodes) elements") }
        guard depth <= limits.maxDepth else { throw Violation(message: "nested deeper than \(limits.maxDepth) at \(path)") }

        switch node {
        case let .stack(stack):
            for (i, child) in stack.children.enumerated() { try walk(child, depth: depth + 1, path: "\(path).children[\(i)]") }
        case let .grid(grid):
            guard (1...limits.maxGridColumns).contains(grid.columns) else {
                throw Violation(message: "grid columns must be 1–\(limits.maxGridColumns) at \(path)")
            }
            for (i, child) in grid.children.enumerated() { try walk(child, depth: depth + 1, path: "\(path).children[\(i)]") }
        case let .text(text):
            try check(text.text, path)
        case let .value(value):
            try check(value.label, path); try check(value.bind, path); try check(value.thresholds, path)
        case let .gauge(gauge):
            try check(gauge.label, path); try check(gauge.bind, path); try checkRange(gauge.range, path); try check(gauge.thresholds, path)
        case let .chart(chart):
            try check(chart.label, path); try check(chart.bind, path)
            if let range = chart.range { try checkRange(range, path) }
            if let window = chart.windowSeconds, !(1...limits.maxChartWindowSeconds).contains(window) {
                throw Violation(message: "chart window must be 1–\(limits.maxChartWindowSeconds) s at \(path)")
            }
        case let .button(button):
            try check(button.label, path); try checkSymbol(button.symbol, path); try check(button.action, path)
        case let .slider(slider):
            try check(slider.label, path); try check(slider.bind, path); try checkRange(slider.range, path)
            if let step = slider.step, !(step > 0 && step.isFinite) { throw Violation(message: "slider step must be > 0 at \(path)") }
            try check(slider.action, path)
        case let .toggle(toggle):
            try check(toggle.label, path); try check(toggle.bind, path); try check(toggle.action, path)
        case let .list(list):
            try check(list.label, path); try check(list.emptyText, path)
            guard case .collection = list.bind else { throw Violation(message: "a list needs a collection binding at \(path)") }
            try check(list.bind, path)
            if let limit = list.limit, !(1...limits.maxListRows).contains(limit) {
                throw Violation(message: "list limit must be 1–\(limits.maxListRows) at \(path)")
            }
            guard !inRow else { throw Violation(message: "lists can't be nested at \(path)") }
            inRow = true
            defer { inRow = false }
            try walk(list.row, depth: depth + 1, path: "\(path).row")
        case let .picker(picker):
            try check(picker.label, path); try check(picker.bind, path); try check(picker.action, path)
            guard case .state = picker.options else { throw Violation(message: "picker options must be a state binding at \(path)") }
            try check(picker.options, path)
        case let .progress(progress):
            try check(progress.label, path); try check(progress.bind, path)
            if let range = progress.range { try checkRange(range, path) }
        case let .badge(badge):
            try check(badge.text, path); try check(badge.thresholds, path)
            if let bind = badge.bind { try check(bind, path) }
            guard badge.text != nil || badge.bind != nil else { throw Violation(message: "a badge needs text or a binding at \(path)") }
        case let .symbol(symbol):
            try check(symbol.label, path); try checkSymbol(symbol.name, path)
        case let .unknown(type):
            try check(type, path)
            warnings.append("\(path): \"\(type)\" isn't a level-1 element; shown as a placeholder")
        }
    }

    private func check(_ text: String?, _ path: String) throws {
        if let text, text.count > limits.maxStringLength {
            throw Violation(message: "text longer than \(limits.maxStringLength) characters at \(path)")
        }
    }

    private func check(_ binding: DataBinding, _ path: String) throws {
        guard CatalogLoader.isIdentifier(binding.id), binding.id.count <= limits.maxStringLength else {
            throw Violation(message: "invalid binding \"\(binding.id.prefix(40))\" at \(path)")
        }
        if case .item = binding, !inRow {
            throw Violation(message: "an item binding is only allowed inside a list row at \(path)")
        }
    }

    private func check(_ thresholds: [Threshold]?, _ path: String) throws {
        guard let thresholds else { return }
        guard thresholds.count <= 8, thresholds.allSatisfy({ $0.atLeast.isFinite }) else {
            throw Violation(message: "invalid thresholds at \(path)")
        }
    }

    private func checkRange(_ range: [Double], _ path: String) throws {
        guard range.count == 2, range.allSatisfy(\.isFinite), range[0] < range[1] else {
            throw Violation(message: "range must be [min, max] with min < max at \(path)")
        }
    }

    private func checkSymbol(_ symbol: String?, _ path: String) throws {
        guard let symbol else { return }
        guard symbol.count <= 64, symbol.allSatisfy({ ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "." }) else {
            throw Violation(message: "invalid symbol name at \(path)")
        }
    }

    private mutating func check(_ action: ActionRef, _ path: String) throws {
        guard CatalogLoader.isIdentifier(action.op), action.op.count <= limits.maxStringLength else {
            throw Violation(message: "invalid operation at \(path)")
        }
        for (key, value) in action.params ?? [:] {
            try check(key, path)
            if case let .string(text) = value { try check(text, path) }
            if value.itemField != nil, !inRow {
                throw Violation(message: "\"$item.\" parameters are only allowed inside a list row at \(path)")
            }
        }
        if let available = availableOperations, !available.contains(action.op) {
            warnings.append("\(path): the Mac doesn't offer \(action.op); control disabled")
        }
    }
}
