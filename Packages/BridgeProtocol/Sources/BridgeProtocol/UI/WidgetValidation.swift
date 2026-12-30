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
    /// Level 2 metadata (empty or nil from older agents).
    public var summary: String? = nil
    public var symbol: String? = nil
    /// Level 6: a built-in logo for Add Widget (`BundledIcon`).
    public var image: String? = nil
    /// Sizes offered, small to large (all three when the agent names none).
    public var sizes: [WidgetSize] = WidgetSize.allCases
    /// Checked layouts per size; sizes without one draw the status's node.
    public var layouts: [WidgetSize: UINode] = [:]
    public var options: [WidgetOption] = []

    /// The node to draw at `size`, or nil when the widget can't be drawn.
    public func node(for size: WidgetSize) -> UINode? {
        switch status {
        case let .ready(root):
            let fitted = sizes.contains(size) ? size : (sizes.min { abs(rank($0) - rank(size)) < abs(rank($1) - rank(size)) } ?? size)
            return layouts[fitted] ?? root
        case let .fallback(node): return node
        case .needsUpdate, .rejected: return nil
        }
    }

    /// The offered size nearest to `size`.
    public func fitting(_ size: WidgetSize) -> WidgetSize {
        sizes.contains(size) ? size : (sizes.min { abs(rank($0) - rank(size)) < abs(rank($1) - rank(size)) } ?? size)
    }

    private func rank(_ size: WidgetSize) -> Int { WidgetSize.allCases.firstIndex(of: size) ?? 1 }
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
        var widget = ValidatedWidget(
            id: definition.id, title: definition.title,
            status: usingFallback ? .fallback(shown) : .ready(shown),
            warnings: walker.warnings
        )
        guard !usingFallback, rendererLevel >= 2 else { return widget }
        widget.summary = definition.summary.map { String($0.prefix(limits.maxStringLength)) }
        if let symbol = definition.symbol, symbol.count <= 64, isIdentifier(symbol) { widget.symbol = symbol }
        if let image = definition.image, image.count <= 64, isIdentifier(image) { widget.image = image }
        widget.sizes = definition.offeredSizes
        for (key, node) in definition.layouts ?? [:] {
            guard let size = WidgetSize(rawValue: key) else {
                widget.warnings.append("layout for unknown size \"\(key)\" ignored")
                continue
            }
            var layoutWalker = Walker(limits: limits, availableOperations: availableOperations)
            do {
                try layoutWalker.walk(node, depth: 1, path: "layouts.\(key)")
                widget.layouts[size] = node
                widget.warnings += layoutWalker.warnings
            } catch let error as Walker.Violation {
                widget.warnings.append("layout \(key) ignored: \(error.message)")
            } catch {
                widget.warnings.append("layout \(key) ignored")
            }
        }
        widget.options = (definition.options ?? []).prefix(20).filter { option in
            isIdentifier(option.key) && option.title.count <= limits.maxStringLength && (option.choices?.count ?? 0) <= limits.maxListRows
        }
        return widget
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
            try check(stack.whenItem, path)
            if let key = stack.whenState?.key { try check(DataBinding.state(key), path) }
            for (i, child) in stack.children.enumerated() { try walk(child, depth: depth + 1, path: "\(path).children[\(i)]") }
        case let .grid(grid):
            guard (1...limits.maxGridColumns).contains(grid.columns) else {
                throw Violation(message: "grid columns must be 1–\(limits.maxGridColumns) at \(path)")
            }
            if let width = grid.minColumnWidth, !(width.isFinite && (80...800).contains(width)) {
                throw Violation(message: "grid minColumnWidth must be 80–800 at \(path)")
            }
            for (i, child) in grid.children.enumerated() { try walk(child, depth: depth + 1, path: "\(path).children[\(i)]") }
        case let .text(text):
            try check(text.text, path)
        case let .value(value):
            try check(value.label, path); try check(value.bind, path); try check(value.thresholds, path)
            if let tone = value.tone { try check(tone, path) }
            try check(value.inline, path)
        case let .gauge(gauge):
            try check(gauge.label, path); try check(gauge.bind, path); try checkRange(gauge.range, path); try check(gauge.thresholds, path)
        case let .chart(chart):
            try check(chart.label, path); try check(chart.bind, path)
            if let range = chart.range { try checkRange(range, path) }
            if let window = chart.windowSeconds, !(1...limits.maxChartWindowSeconds).contains(window) {
                throw Violation(message: "chart window must be 1–\(limits.maxChartWindowSeconds) s at \(path)")
            }
        case let .button(button):
            try check(button.label, path); try check(button.progressLabel, path); try checkSymbol(button.symbol, path); try check(button.action, path)
        case let .slider(slider):
            try check(slider.label, path); try check(slider.bind, path); try checkRange(slider.range, path)
            if let step = slider.step, !(step > 0 && step.isFinite) { throw Violation(message: "slider step must be > 0 at \(path)") }
            try check(slider.action, path); try checkSymbol(slider.symbol, path)
        case let .toggle(toggle):
            try check(toggle.label, path); try check(toggle.bind, path); try check(toggle.action, path)
            try checkSymbol(toggle.symbol, path); try checkSymbol(toggle.onSymbol, path)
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
            if let action = list.rowAction { try check(action, "\(path).rowAction") }
            try walk(list.row, depth: depth + 1, path: "\(path).row")
            // Level 8.
            if let grow = list.growLimit, !(1...limits.maxListRows).contains(grow) {
                throw Violation(message: "list growLimit must be 1–\(limits.maxListRows) at \(path)")
            }
            if let columns = list.columns, !(1...3).contains(columns) {
                throw Violation(message: "list columns must be 1–3 at \(path)")
            }
            try check(list.spokenField, path); try check(list.footer, path); try check(list.groupField, path)
            if let details = list.details {
                guard details.groups.count <= 8, details.groups.allSatisfy({ $0.lines.count <= 12 }) else {
                    throw Violation(message: "row details allow 8 groups of 12 lines at \(path)")
                }
                try check(details.noteField, path)
                for line in details.groups.flatMap(\.lines) {
                    try check(line.label, path); try check(line.field, path); try check(line.noteField, path)
                }
                if let actions = details.actions { try walk(actions, depth: depth + 1, path: "\(path).details.actions") }
            }
        case let .picker(picker):
            try check(picker.label, path); try check(picker.bind, path); try check(picker.action, path)
            guard case .state = picker.options else { throw Violation(message: "picker options must be a state binding at \(path)") }
            try check(picker.options, path)
        case let .progress(progress):
            try check(progress.label, path); try check(progress.bind, path)
            if let range = progress.range { try checkRange(range, path) }
            if let levelBind = progress.levelBind { try check(levelBind, path) }
            try check(progress.caption, path)
            if let spoken = progress.spoken { try check(spoken, path) }
        case let .badge(badge):
            try check(badge.text, path); try check(badge.thresholds, path)
            if let bind = badge.bind { try check(bind, path) }
            guard badge.text != nil || badge.bind != nil else { throw Violation(message: "a badge needs text or a binding at \(path)") }
            for (text, name) in badge.symbols ?? [:] { try check(text, path); try checkSymbol(name, path) }
            for text in (badge.levels ?? [:]).keys { try check(text, path) }
            if let tone = badge.tone { try check(tone, path) }
            try check(badge.inline, path)
        case let .symbol(symbol):
            try check(symbol.label, path); try checkSymbol(symbol.name, path); try checkSymbol(symbol.image, path)
            if let bind = symbol.bind { try check(bind, path) }
            if let levelBind = symbol.levelBind { try check(levelBind, path) }
        case let .artwork(artwork):
            try check(artwork.label, path); try check(artwork.bind, path); try checkSymbol(artwork.placeholder, path)
            if let labelBind = artwork.labelBind { try check(labelBind, path) }
            guard CatalogLoader.isIdentifier(artwork.op), artwork.op.count <= limits.maxStringLength else {
                throw Violation(message: "invalid artwork operation at \(path)")
            }
            if let size = artwork.size, !(artwork.icon == true ? ArtworkNode.iconSizeRange : ArtworkNode.sizeRange).contains(size) {
                throw Violation(message: "artwork size must be 32–120 at \(path)")
            }
        case let .unknown(type):
            try check(type, path)
            warnings.append("\(path): \"\(type)\" isn't a level-1 element; shown as a placeholder")
        }
    }

    private func check(_ inline: InlineSymbol?, _ path: String) throws {
        guard let inline else { return }
        try check(inline.bind, path)
        if let text = inline.text { try check(text, path) }
        if let tone = inline.tone { try check(tone, path) }
        if let spoken = inline.spoken { try check(spoken, path) }
    }

    private func check(_ text: String?, _ path: String) throws {
        if let text, text.count > limits.maxStringLength {
            throw Violation(message: "text longer than \(limits.maxStringLength) characters at \(path)")
        }
    }

    private func check(_ binding: DataBinding, _ path: String) throws {
        // `$config.<key>` is replaced by the widget's option value before drawing (level 2).
        let name = binding.id.replacingOccurrences(of: "$config.", with: "config.")
        guard CatalogLoader.isIdentifier(name), binding.id.count <= limits.maxStringLength else {
            throw Violation(message: "invalid binding \"\(binding.id.prefix(40))\" at \(path)")
        }
        if case .item = binding, !inRow {
            throw Violation(message: "an item binding is only allowed inside a list row at \(path)")
        }
    }

    private func check(_ thresholds: [Threshold]?, _ path: String) throws {
        guard let thresholds else { return }
        guard thresholds.count <= 8, thresholds.allSatisfy({ $0.atLeast.isFinite && ($0.below?.isFinite ?? true) }) else {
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
        try check(action.failureText, path)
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
