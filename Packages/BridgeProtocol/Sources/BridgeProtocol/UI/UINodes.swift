import Foundation

/// One element of an agent-defined widget (renderer level 1, ADR-020).
///
/// Wire shape: a JSON object tagged by `type`, with the case's fields beside it:
/// `{"type":"gauge","label":"CPU","bind":{"metric":"cpu.total"},"range":[0,100]}`.
/// An unknown `type` decodes to `.unknown` and is drawn as a placeholder, so a
/// newer agent never breaks an older companion.
public indirect enum UINode: Sendable, Equatable {
    case stack(StackNode)
    case grid(GridNode)
    case text(TextNode)
    case value(ValueNode)
    case gauge(GaugeNode)
    case chart(ChartNode)
    case button(ButtonNode)
    case slider(SliderNode)
    case toggle(ToggleNode)
    case list(ListNode)
    case picker(PickerNode)
    case progress(ProgressNode)
    case badge(BadgeNode)
    case symbol(SymbolNode)
    case artwork(ArtworkNode)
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
        case .list: "list"
        case .picker: "picker"
        case .progress: "progress"
        case .badge: "badge"
        case .symbol: "symbol"
        case .artwork: "artwork"
        case let .unknown(type): type
        }
    }

    public var children: [UINode] {
        switch self {
        case let .stack(node): node.children
        case let .grid(node): node.children
        case let .list(node): [node.row] + (node.details?.actions.map { [$0] } ?? [])
        default: []
        }
    }

    /// What this element itself reads, without its children. No `default`:
    /// a new primitive must say what it reads, or its data is never
    /// subscribed to.
    public var bindings: [DataBinding] {
        switch self {
        case let .stack(node): node.whenState.map { [.state($0.key)] } ?? []
        case .grid, .text, .button, .unknown: []
        case let .value(node): [node.bind] + node.levelEightBindings
        case let .gauge(node): [node.bind]
        case let .chart(node): [node.bind]
        case let .slider(node): [node.bind]
        case let .toggle(node): [node.bind]
        case let .list(node): [node.bind] + (node.pinned.map { [.state($0.equalsState)] } ?? [])
        case let .picker(node): [node.bind, node.options]
        case let .progress(node): [node.bind, node.levelBind, node.spoken].compactMap(\.self)
        case let .badge(node): [node.bind].compactMap(\.self) + node.levelEightBindings
        case let .symbol(node): [node.bind, node.levelBind].compactMap(\.self)
        case let .artwork(node): [node.bind, node.labelBind].compactMap(\.self)
        }
    }

    /// Everything the tree reads.
    public var allBindings: Set<DataBinding> {
        children.reduce(into: Set(bindings)) { $0.formUnion($1.allBindings) }
    }

    /// The primitives renderer level 1 draws (frozen 2026-12-13, ADR-020).
    public static let level1Types: Set<String> = [
        "stack", "grid", "text", "value", "gauge", "chart", "button", "slider", "toggle",
        "list", "picker", "progress", "badge", "symbol",
    ]

    /// Every primitive this build draws, sent in `session.hello`.
    public static let supportedTypes: Set<String> = level1Types.union(["artwork"])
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
        case "list": self = .list(try ListNode(from: decoder))
        case "picker": self = .picker(try PickerNode(from: decoder))
        case "progress": self = .progress(try ProgressNode(from: decoder))
        case "badge": self = .badge(try BadgeNode(from: decoder))
        case "symbol": self = .symbol(try SymbolNode(from: decoder))
        case "artwork": self = .artwork(try ArtworkNode(from: decoder))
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
        case let .list(node): try node.encode(to: encoder)
        case let .picker(node): try node.encode(to: encoder)
        case let .progress(node): try node.encode(to: encoder)
        case let .badge(node): try node.encode(to: encoder)
        case let .symbol(node): try node.encode(to: encoder)
        case let .artwork(node): try node.encode(to: encoder)
        case .unknown: break
        }
    }
}

// MARK: - Layout

public struct StackNode: Codable, Sendable, Equatable {
    public var axis: Axis
    public var spacing: Spacing?
    public var children: [UINode]
    /// Drawn only when a widget option has this value (level 2; older
    /// renderers draw the stack always).
    public var when: ConfigCondition?
    /// Inside a list row: drawn only when the row's field of this name is
    /// true, a non-zero number or non-empty text (a row's volume slider only
    /// where it has volume). Level 2.
    public var whenItem: String?
    /// Drawn only while the state value at `key` equals `equals` (Now
    /// Playing's buttons by `media.state`). Level 3.
    public var whenState: ConfigCondition?
    /// Level 6, horizontal stacks: the last child at the trailing edge (the
    /// AI cards' "45%" … limit icon). Older companions draw it after the others.
    public var spread: Bool?
    /// Level 6, vertical stacks: centred in the space the card has left, its
    /// text centred and up to 3 lines (Antigravity's "Not signed in").
    public var centred: Bool?

    public init(axis: Axis, spacing: Spacing? = nil, children: [UINode], when: ConfigCondition? = nil, whenItem: String? = nil,
                whenState: ConfigCondition? = nil, spread: Bool? = nil, centred: Bool? = nil) {
        self.spread = spread
        self.centred = centred
        self.axis = axis
        self.spacing = spacing
        self.children = children
        self.when = when
        self.whenItem = whenItem
        self.whenState = whenState
    }
}

public struct GridNode: Codable, Sendable, Equatable {
    public var columns: Int
    public var children: [UINode]
    /// Level 9: the narrowest a column may be, in points; a narrower card
    /// gets fewer columns (Antigravity's model groups side by side on iPad,
    /// stacked on iPhone). Older companions always draw `columns`.
    public var minColumnWidth: Double?

    public init(columns: Int, children: [UINode], minColumnWidth: Double? = nil) {
        self.columns = columns
        self.children = children
        self.minColumnWidth = minColumnWidth
    }
}

// MARK: - Display

public struct TextNode: Codable, Sendable, Equatable {
    public var text: String
    public var style: TextStyle?

    public init(text: String, style: TextStyle? = nil) {
        self.text = text
        self.style = style
    }
}

public struct ValueNode: Codable, Sendable, Equatable {
    public var label: String?
    public var bind: DataBinding
    public var format: ValueFormat
    public var thresholds: [Threshold]?
    /// Text values only: drawn in this style, without the value's large
    /// numeric look (a song's title and artist). Level 3.
    public var style: TextStyle?
    /// Text values only: one line that scrolls when it doesn't fit (still,
    /// truncated, with Reduce Motion). Level 3.
    public var marquee: Bool?
    /// Level 8: a tone word that colours the text (`Tone`): a Bluetooth
    /// device's name in the secondary colour while it isn't connected.
    public var tone: DataBinding?
    /// Level 8: a symbol drawn with the text (the globe after a server's name).
    public var inline: InlineSymbol?

    public init(label: String? = nil, bind: DataBinding, format: ValueFormat, thresholds: [Threshold]? = nil,
                style: TextStyle? = nil, marquee: Bool? = nil, tone: DataBinding? = nil, inline: InlineSymbol? = nil) {
        self.tone = tone
        self.inline = inline
        self.label = label
        self.bind = bind
        self.format = format
        self.thresholds = thresholds
        self.style = style
        self.marquee = marquee
    }
}

public struct GaugeNode: Codable, Sendable, Equatable {
    public var label: String
    public var bind: DataBinding
    public var range: [Double]          // [min, max]
    public var format: ValueFormat?
    public var thresholds: [Threshold]?

    public init(label: String, bind: DataBinding, range: [Double], format: ValueFormat? = nil, thresholds: [Threshold]? = nil) {
        self.label = label
        self.bind = bind
        self.range = range
        self.format = format
        self.thresholds = thresholds
    }
}

public struct ChartNode: Codable, Sendable, Equatable {
    public var label: String
    public var bind: DataBinding
    public var kind: ChartKind?
    public var windowSeconds: Int?
    public var range: [Double]?
    public var format: ValueFormat?

    public init(label: String, bind: DataBinding, kind: ChartKind? = nil, windowSeconds: Int? = nil, range: [Double]? = nil, format: ValueFormat? = nil) {
        self.label = label
        self.bind = bind
        self.kind = kind
        self.windowSeconds = windowSeconds
        self.range = range
        self.format = format
    }
}

// MARK: - Input

public struct ButtonNode: Codable, Sendable, Equatable {
    public var label: String           // also the accessibility label
    public var symbol: String?         // SF Symbol name; no remote images
    public var iconOnly: Bool?
    public var action: ActionRef
    /// Icon-only buttons: a round glass button (media transport, D9).
    /// Level 3; older renderers draw the plain button.
    public var style: ButtonLook?
    /// Shown dimmed and can't be tapped (Previous with no song). Level 3.
    public var disabled: Bool?
    /// Level 7: what the button does to the Mac, for its colour. Without it
    /// the companion guesses from the operation and the English label.
    public var role: ActionRole?
    /// Level 7: shown while the Mac works on it ("Quitting…").
    public var progressLabel: String?

    public init(label: String, symbol: String? = nil, iconOnly: Bool? = nil, action: ActionRef,
                style: ButtonLook? = nil, disabled: Bool? = nil, role: ActionRole? = nil, progressLabel: String? = nil) {
        self.role = role
        self.progressLabel = progressLabel
        self.label = label
        self.symbol = symbol
        self.iconOnly = iconOnly
        self.action = action
        self.style = style
        self.disabled = disabled
    }
}

public struct SliderNode: Codable, Sendable, Equatable {
    public var label: String
    public var bind: DataBinding
    public var range: [Double]
    public var step: Double?
    public var format: ValueFormat?
    public var action: ActionRef
    /// Drawn after the track in place of the label and value text; the
    /// label stays for VoiceOver (Now Playing's volume). Level 3.
    public var symbol: String?

    public init(label: String, bind: DataBinding, range: [Double], step: Double? = nil, format: ValueFormat? = nil, action: ActionRef,
                symbol: String? = nil) {
        self.label = label
        self.bind = bind
        self.range = range
        self.step = step
        self.format = format
        self.action = action
        self.symbol = symbol
    }
}

public struct ToggleNode: Codable, Sendable, Equatable {
    public var label: String
    public var bind: DataBinding
    public var action: ActionRef
    /// A round 44 pt button showing `symbol` when off and `onSymbol`, filled
    /// with the app colour, when on (Now Playing's Mute). Level 3.
    public var symbol: String?
    public var onSymbol: String?
    /// Same as above: the round button, without the switch and its label
    /// text (VoiceOver still reads the label). Level 3.
    public var iconOnly: Bool?

    public init(label: String, bind: DataBinding, action: ActionRef, symbol: String? = nil, onSymbol: String? = nil, iconOnly: Bool? = nil) {
        self.label = label
        self.bind = bind
        self.action = action
        self.symbol = symbol
        self.onSymbol = onSymbol
        self.iconOnly = iconOnly
    }
}

/// What a button does (level 7). It only sets the look: whether an action
/// needs confirmation comes from the capability list (ADR-020).
public enum ActionRole: String, Codable, Sendable {
    case standard
    /// Something stops, closes or is deleted: red (D6).
    case destructive
    public init(from decoder: Decoder) throws { self = try decodeTolerant(decoder, fallback: .standard) }
}

/// Icon-only button looks (level 3).
public enum ButtonLook: String, Codable, Sendable {
    /// Clear glass circle.
    case glass
    /// Glass tinted with the app colour, white symbol: the one main button of a group.
    case glassProminent
    public init(from decoder: Decoder) throws { self = try decodeTolerant(decoder, fallback: .glass) }
}

/// A picture the agent provides on request (the song's album cover). `bind`
/// is a state value holding the picture's id ("" for none); the renderer
/// asks `op` with `{"id": …}` for the JPEG once per id and shows
/// `placeholder` (an SF Symbol on a plain tile) meanwhile and when there is
/// none. `size` is the square's side in points. Level 3; older renderers
/// skip it.
public struct ArtworkNode: Codable, Sendable, Equatable {
    public var bind: DataBinding
    public var op: String
    public var placeholder: String
    /// VoiceOver reads "<label>, <value of labelBind>" ("Album cover, Slow Tide").
    public var label: String
    public var labelBind: DataBinding?
    public var size: Double?
    /// Level 6: an app icon (`apps.icon`): drawn as it is (transparent, not
    /// clipped), the placeholder symbol plain until it arrives. Reads `bind`
    /// from the list row too.
    public var icon: Bool?

    public static let sizeRange: ClosedRange<Double> = 32...120
    public static let iconSizeRange: ClosedRange<Double> = 20...120

    public init(bind: DataBinding, op: String, placeholder: String, label: String, labelBind: DataBinding? = nil, size: Double? = nil,
                icon: Bool? = nil) {
        self.icon = icon
        self.bind = bind
        self.op = op
        self.placeholder = placeholder
        self.label = label
        self.labelBind = labelBind
        self.size = size
    }
}

// MARK: - Collections and status (frozen in level 1, decision log 2026-12-13)

/// Rows from a collection binding (`{"collection": "process.top"}`); inside
/// `row`, `{"item": "field"}` bindings read the current row and an action
/// parameter `"$item.<field>"` is replaced by that row's field.
public struct ListNode: Codable, Sendable, Equatable {
    public var label: String?
    public var bind: DataBinding
    public var row: UINode
    public var limit: Int?
    public var emptyText: String?
    /// With `limit`: rows past the limit stay reachable through an "All N"
    /// button that opens the whole list in a sheet titled `label` (level 2).
    public var showsAll: Bool?
    /// A row whose `field` equals `value` is always among the first `limit`
    /// rows (the current output, say). Level 2.
    public var pinned: RowMatch?
    /// The whole row is a button that performs this (`"$item.<field>"`
    /// parameters read the row). With `pinned`, the list is a choice: the
    /// pinned row is the selected one (a tick, `.isSelected`), tapping it
    /// does nothing, and the tapped row shows "Switching…" and, if it fails,
    /// "Couldn’t switch. Is it on?" (design WOutput). Level 2.
    public var rowAction: ActionRef?
    /// Level 8: where cards grow with their rows (iPhone), up to this many
    /// rows instead of `limit`; the card is as tall as they need.
    public var growLimit: Int?
    /// Level 8: on a wide card (iPad large) the rows flow into this many columns.
    public var columns: Int?
    /// Level 8: tapping a row opens a sheet with these details and the row's buttons.
    public var details: RowDetails?
    /// Level 8: the row field VoiceOver reads for the row's text ("my-app,
    /// port 5173, reachable on the network, running for 12 minutes").
    public var spokenField: String?
    /// Level 8: a line under the rows in the "All N" sheet ("Only servers
    /// started in Terminal can be restarted here."). Older companions show `emptyText` there.
    public var footer: String?
    /// Level 8: in the "All N" sheet, rows are grouped under the text of
    /// this field ("Connected", "Not connected"), in the order they come.
    public var groupField: String?

    public init(label: String? = nil, bind: DataBinding, row: UINode, limit: Int? = nil, emptyText: String? = nil,
                showsAll: Bool? = nil, pinned: RowMatch? = nil, rowAction: ActionRef? = nil,
                growLimit: Int? = nil, columns: Int? = nil, details: RowDetails? = nil, spokenField: String? = nil,
                footer: String? = nil, groupField: String? = nil) {
        self.growLimit = growLimit
        self.columns = columns
        self.details = details
        self.spokenField = spokenField
        self.footer = footer
        self.groupField = groupField
        self.label = label
        self.bind = bind
        self.row = row
        self.limit = limit
        self.emptyText = emptyText
        self.showsAll = showsAll
        self.pinned = pinned
        self.rowAction = rowAction
    }
}

/// A choice from options the agent provides as state
/// (`options: {"state": "audio.outputs"}`, a list of rows with `id` and `label`).
public struct PickerNode: Codable, Sendable, Equatable {
    public var label: String
    public var bind: DataBinding
    public var options: DataBinding
    public var action: ActionRef

    public init(label: String, bind: DataBinding, options: DataBinding, action: ActionRef) {
        self.label = label
        self.bind = bind
        self.options = options
        self.action = action
    }
}

/// A linear bar (battery, long tasks); `gauge` covers circular.
public struct ProgressNode: Codable, Sendable, Equatable {
    public var label: String
    public var bind: DataBinding
    public var range: [Double]?
    public var format: ValueFormat?
    /// A level word ("normal", "warning", "critical") that colours the fill
    /// instead of the app colour (Battery). Level 4.
    public var levelBind: DataBinding?
    /// Only the bar: no number or label above it. Level 4.
    public var barOnly: Bool?
    /// Level 9: the word drawn after the number ("34% used"); `label` is
    /// then only spoken. Older companions draw `label` there.
    public var caption: String?
    /// Level 9: words VoiceOver reads after the value ("Almost out").
    public var spoken: DataBinding?

    public init(label: String, bind: DataBinding, range: [Double]? = nil, format: ValueFormat? = nil,
                levelBind: DataBinding? = nil, barOnly: Bool? = nil, caption: String? = nil, spoken: DataBinding? = nil) {
        self.caption = caption
        self.spoken = spoken
        self.label = label
        self.bind = bind
        self.range = range
        self.format = format
        self.levelBind = levelBind
        self.barOnly = barOnly
    }
}

/// How a badge is drawn (level 4).
public enum BadgeStyle: String, Codable, Sendable {
    /// Coloured or secondary text (the default).
    case plain
    /// A filled capsule in the level's colour with white text; on a small
    /// card, a filled circle with only the symbol.
    case chip
    /// A full-width filled capsule in the level's colour with white text.
    case banner
    public init(from decoder: Decoder) throws { self = try decodeTolerant(decoder, fallback: .plain) }
}

/// A status chip: fixed `text`, or the bound value, coloured by `level` or thresholds.
public struct BadgeNode: Codable, Sendable, Equatable {
    public var text: String?
    public var bind: DataBinding?
    public var level: ThresholdLevel?
    public var thresholds: [Threshold]?
    /// Drawn at the trailing end of the card's title row instead of in
    /// place (Memory's pressure, Battery's "Plugged in"). Level 3; older
    /// companions draw it in place.
    public var inTitleRow: Bool?
    /// The level of a text value that isn't a level word ("Plugged in":
    /// normal), compared without case. Text not listed is plain. Level 3.
    public var levels: [String: ThresholdLevel]?
    /// Level 4: chip or banner instead of text.
    public var style: BadgeStyle?
    /// Level 4: an SF Symbol per text value ("Plugged in": "bolt.fill"),
    /// compared without case, drawn before the text.
    public var symbols: [String: String]?
    /// Level 8: a tone word that colours the text (`Tone`): a low battery's
    /// "15% Low" in red.
    public var tone: DataBinding?
    /// Level 8: a symbol drawn with the text (a battery before "64%").
    public var inline: InlineSymbol?
    /// Level 8: a small spinner before the text ("Restarting…").
    public var busy: Bool?

    public init(text: String? = nil, bind: DataBinding? = nil, level: ThresholdLevel? = nil, thresholds: [Threshold]? = nil,
                inTitleRow: Bool? = nil, levels: [String: ThresholdLevel]? = nil, style: BadgeStyle? = nil,
                symbols: [String: String]? = nil, tone: DataBinding? = nil, inline: InlineSymbol? = nil, busy: Bool? = nil) {
        self.tone = tone
        self.inline = inline
        self.busy = busy
        self.style = style
        self.symbols = symbols
        self.text = text
        self.bind = bind
        self.level = level
        self.thresholds = thresholds
        self.inTitleRow = inTitleRow
        self.levels = levels
    }
}

/// Icons built into the companion (level 6), named by `SymbolNode.image`.
/// Logos keep their own colours; glyphs take the symbol's colour.
public enum BundledIcon: String, CaseIterable, Sendable {
    case claude = "brand.claude"
    case antigravity = "brand.antigravity"
    case fiveHourLimit = "limit.fivehour"

    /// Drawn in the symbol's colour (a template), not its own colours.
    public var isGlyph: Bool { self == .fiveHourLimit }
}

/// An SF Symbol (no remote images), with the label VoiceOver reads.
public struct SymbolNode: Codable, Sendable, Equatable {
    public var name: String
    public var label: String
    public var level: ThresholdLevel?
    /// Reads the symbol name from data (`{"item": "symbol"}` in a list row);
    /// `name` is used when the value is missing or not a valid name. Level 2.
    public var bind: DataBinding?
    /// Drawn in a small rounded tile, filled with the app colour on a list's
    /// selected row (design WOutput). Level 2.
    public var tile: Bool?
    /// Level 4: replaces the card's own symbol at the start of the title row
    /// (Battery's level icon). Older companions draw it in place.
    public var inTitleRow: Bool?
    /// Level 4: a level word that colours the symbol with the level's fill colour.
    public var levelBind: DataBinding?
    /// Level 6: an icon built into the companion (`BundledIcon`), drawn
    /// instead of `name` when the companion has it (brand logos, the 5-hour
    /// limit glyph). Older companions draw `name`.
    public var image: String?
    /// Level 6: drawn in the label colour instead of the app colour.
    public var labelColour: Bool?
    /// Level 9: footnote size, in the secondary colour unless `labelColour`,
    /// beside a short name (the AI cards' limits). Older companions draw it
    /// at body size.
    public var small: Bool?

    public init(name: String, label: String, level: ThresholdLevel? = nil, bind: DataBinding? = nil, tile: Bool? = nil,
                inTitleRow: Bool? = nil, levelBind: DataBinding? = nil, image: String? = nil, labelColour: Bool? = nil,
                small: Bool? = nil) {
        self.small = small
        self.image = image
        self.labelColour = labelColour
        self.inTitleRow = inTitleRow
        self.levelBind = levelBind
        self.name = name
        self.label = label
        self.level = level
        self.bind = bind
        self.tile = tile
    }
}

// MARK: - Level 8 row parts

/// How text is coloured from data (level 8). Unknown words draw the default colour.
public enum Tone: String, Sendable, CaseIterable {
    /// The label colour (a connected device's name).
    case label
    /// The secondary colour (a device that isn't connected, "This Mac only").
    case secondary
    case normal, warning, critical
}

/// A symbol drawn with a row's title or caption (level 8): the globe after
/// a server's name, a battery before "64%". `bind` holds the SF Symbol's
/// name; an empty or invalid name draws nothing. `text` is a second piece of
/// text after the main one, in the same colour as the symbol ("15%" "Low").
public struct InlineSymbol: Codable, Sendable, Equatable {
    public var bind: DataBinding
    public var text: DataBinding?
    /// A tone word for the symbol's colour (`Tone`); else the text's colour.
    public var tone: DataBinding?
    /// After the text instead of before it.
    public var trailing: Bool?
    /// What VoiceOver reads for it, from data ("reachable on the network");
    /// nil: it is decoration.
    public var spoken: DataBinding?

    public init(bind: DataBinding, text: DataBinding? = nil, tone: DataBinding? = nil, trailing: Bool? = nil, spoken: DataBinding? = nil) {
        self.bind = bind
        self.text = text
        self.tone = tone
        self.trailing = trailing
        self.spoken = spoken
    }

    var bindings: [DataBinding] { [bind, text, tone, spoken].compactMap(\.self) }
}

/// A sheet describing one list row (level 8, V16Details): groups of label
/// and value lines read from the row's fields, then `actions` (the row's
/// buttons, drawn full width) and a note under them.
public struct RowDetails: Codable, Sendable, Equatable {
    public var groups: [DetailGroup]
    public var actions: UINode?
    /// A row field shown under the buttons ("Background services can’t be
    /// restarted from here."); empty: nothing.
    public var noteField: String?

    public init(groups: [DetailGroup], actions: UINode? = nil, noteField: String? = nil) {
        self.groups = groups
        self.actions = actions
        self.noteField = noteField
    }
}

/// One rounded group of detail lines.
public struct DetailGroup: Codable, Sendable, Equatable {
    public var lines: [DetailLine]
    public init(lines: [DetailLine]) { self.lines = lines }
}

/// "Ports  :5173, :24678": a label and a row field. A line whose field is
/// missing or empty isn't drawn. `noteField` adds a smaller line under it
/// ("Other devices on your Wi-Fi can open it.").
public struct DetailLine: Codable, Sendable, Equatable {
    public var label: String
    public var field: String
    public var noteField: String?

    public init(label: String, field: String, noteField: String? = nil) {
        self.label = label
        self.field = field
        self.noteField = noteField
    }
}

extension ValueNode {
    var levelEightBindings: [DataBinding] { [tone].compactMap(\.self) + (inline?.bindings ?? []) }
}

extension BadgeNode {
    var levelEightBindings: [DataBinding] { [tone].compactMap(\.self) + (inline?.bindings ?? []) }
}

// MARK: - Values

/// Where a primitive reads its value: a metric stream or agent state.
public enum DataBinding: Sendable, Equatable, Hashable, Codable {
    case metric(String)       // "cpu.total", from metrics.subscribe
    case state(String)        // "audio.volume", from state.subscribe
    case collection(String)   // "process.top": rows for a list
    case item(String)         // a field of the current list row

    private enum Keys: String, CodingKey { case metric, state, collection, item }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        if let metric = try container.decodeIfPresent(String.self, forKey: .metric) {
            self = .metric(metric)
        } else if let state = try container.decodeIfPresent(String.self, forKey: .state) {
            self = .state(state)
        } else if let collection = try container.decodeIfPresent(String.self, forKey: .collection) {
            self = .collection(collection)
        } else if let item = try container.decodeIfPresent(String.self, forKey: .item) {
            self = .item(item)
        } else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath, debugDescription: "binding needs \"metric\", \"state\", \"collection\" or \"item\""
            ))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        switch self {
        case let .metric(id): try container.encode(id, forKey: .metric)
        case let .state(path): try container.encode(path, forKey: .state)
        case let .collection(id): try container.encode(id, forKey: .collection)
        case let .item(field): try container.encode(field, forKey: .item)
        }
    }

    public var id: String {
        switch self {
        case let .metric(id), let .state(id), let .collection(id), let .item(id): id
        }
    }

    /// The `state.subscribe` topic a state path or collection belongs to
    /// ("audio.volume" -> "audio"); nil for metrics and row fields.
    public var stateTopic: String? {
        switch self {
        case let .state(path), let .collection(path): path.split(separator: ".").first.map(String.init)
        case .metric, .item: nil
        }
    }

    /// The `metrics.subscribe` group a metric belongs to.
    public var metricGroup: MetricGroup? {
        if case let .metric(id) = self { MetricGroup(metricID: id) } else { nil }
    }
}

/// An operation call. A parameter value of `"$value"` is replaced by the
/// control's current value (slider position, toggle state).
public struct ActionRef: Codable, Sendable, Equatable {
    public var op: String
    public var params: [String: ParamValue]?
    /// Level 6: state values the action leads to (Pause: `media.playing`
    /// false). The companion shows them at once, until the Mac's state says
    /// the same, the action fails, or `expectationSeconds` pass. Older
    /// companions wait for the Mac.
    public var expect: [String: ParamValue]?
    /// Level 7: the sentence shown when it fails ("Couldn’t quit {label}."),
    /// before the Mac's reason. `{label}` is the row's `label` field.
    public var failureText: String?

    public static let expectationSeconds: Double = 4
    public static let labelPlaceholder = "{label}"

    public init(op: String, params: [String: ParamValue]? = nil, expect: [String: ParamValue]? = nil, failureText: String? = nil) {
        self.failureText = failureText
        self.op = op
        self.params = params
        self.expect = expect
    }
}

public enum ParamValue: Sendable, Equatable, Codable, CustomStringConvertible {
    case string(String)
    case number(Double)
    case bool(Bool)

    public static let controlValue = ParamValue.string("$value")

    /// `"$item.<field>"`: the field's name, inside a list row.
    public var itemField: String? {
        guard case let .string(text) = self, text.hasPrefix("$item.") else { return nil }
        let field = String(text.dropFirst(6))
        return field.isEmpty ? nil : field
    }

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
    /// When set, the level applies below this value instead (free space, battery). Level 2.
    public var below: Double?
    /// A widget option whose number replaces the bound (`atLeast`, or `below` when set). Level 2.
    public var configKey: String?

    public init(atLeast: Double, level: ThresholdLevel) {
        self.atLeast = atLeast
        self.level = level
    }

    public init(below: Double, level: ThresholdLevel, configKey: String? = nil) {
        self.atLeast = 0
        self.below = below
        self.level = level
        self.configKey = configKey
    }

    /// True when `value` reaches this threshold, with `bound` replacing the stored bound.
    public func matches(_ value: Double, bound: Double? = nil) -> Bool {
        if let below { return value < (bound ?? below) }
        return value >= (bound ?? atLeast)
    }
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
    /// Level 4: a large, heavy number (Battery's "51%").
    case display
    /// Level 4: subheadline text in the label colour (Battery's "Charging").
    case subheadline
    public init(from decoder: Decoder) throws { self = try decodeTolerant(decoder, fallback: .body) }
}

/// `bytes`: memory, 1 GB = 1024³ bytes (Activity Monitor). `storage`
/// (level 5): disk space, 1 GB = 1000³ bytes (Finder, About This Mac).
public enum ValueFormat: String, Codable, Sendable {
    case number, percent, bytes, storage, bytesPerSecond, celsius, duration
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
