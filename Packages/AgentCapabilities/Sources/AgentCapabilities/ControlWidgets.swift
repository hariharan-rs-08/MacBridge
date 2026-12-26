import BridgeProtocol

/// The control deck's widgets (FR-07) in the agent's catalog. They bind to
/// `state.subscribe` paths. `root` is what renderer level 1 draws (the
/// medium, or only, layout); level 2 also reads `summary`, `symbol`,
/// `sizes` and `layouts` (design boards WMedia, WOutput, WMusicApps,
/// WShortcuts, WApps).
public enum ControlWidgets {
    static func keyButton(_ label: String, _ symbol: String, _ key: String) -> UINode {
        .button(ButtonNode(label: label, symbol: symbol, iconOnly: true, action: ActionRef(op: "media.key", params: ["key": .string(key)])))
    }

    static let transport: UINode = .stack(StackNode(axis: .horizontal, spacing: .large, children: [
        keyButton("Previous", "backward.fill", "previous"),
        keyButton("Play or pause", "playpause.fill", "playPause"),
        keyButton("Next", "forward.fill", "next"),
    ]))

    static let song: [UINode] = [
        .value(ValueNode(bind: .state("media.title"), format: .number)),
        .value(ValueNode(bind: .state("media.artist"), format: .number)),
    ]

    /// Mute and the slider, as one row of `audio.volumeControl` (no rows when
    /// the current output has no volume the Mac can set).
    static let volumeControl: UINode = .list(ListNode(
        bind: .collection("audio.volumeControl"),
        row: .stack(StackNode(axis: .horizontal, children: [
            .toggle(ToggleNode(label: "Mute", bind: .item("muted"), action: ActionRef(op: "audio.setMute", params: ["muted": .controlValue]))),
            .slider(SliderNode(label: "Volume", bind: .item("volume"), range: [0, 100], step: 1, format: .percent,
                               action: ActionRef(op: "audio.setVolume", params: ["value": .controlValue]))),
        ])),
        limit: 1, emptyText: ""))

    /// "Volume is set on Wall Display", as one row of `audio.volumeNote`
    /// (no rows when the volume can be set).
    static let volumeNote: UINode = .list(ListNode(
        bind: .collection("audio.volumeNote"),
        row: .stack(StackNode(axis: .horizontal, children: [.badge(BadgeNode(bind: .item("label")))])),
        limit: 1, emptyText: ""))

    static let nowPlayingMedium: UINode = .stack(StackNode(axis: .vertical, spacing: .medium, children: song + [
        transport, volumeControl, volumeNote,
    ]))

    public static let media = WidgetDefinition(
        id: "media.controls", title: "Now Playing",
        root: nowPlayingMedium,
        summary: "Play, skip, volume and mute", symbol: "play.circle", sizes: [.small, .medium],
        layouts: [
            .small: .stack(StackNode(axis: .vertical, spacing: .small, children: song + [transport])),
            .medium: nowPlayingMedium,
        ])

    // MARK: - Sound Output

    static let pinnedCurrent = RowMatch(field: "id", equalsState: "audio.output")
    static let noOutputs = "Add speakers in the Mac’s Sound settings."

    /// The output's SF Symbol in a tile (filled on the current one), its
    /// name, and the kind under it ("Bluetooth"). The whole row is a button
    /// that moves the sound there; a tick marks where it plays now (WOutput).
    static let outputLine: UINode = .stack(StackNode(axis: .horizontal, children: [
        .symbol(SymbolNode(name: "speaker.wave.2", label: "Output", bind: .item("symbol"), tile: true)),
        .value(ValueNode(bind: .item("label"), format: .number)),
        .badge(BadgeNode(bind: .item("detail"))),
    ]))

    static let switchOutput = ActionRef(op: "audio.setOutput", params: ["id": .string("$item.id")])

    static let outputMedium: UINode = .list(ListNode(
        label: "Sound Output", bind: .collection("audio.outputs"), row: outputLine, limit: 3,
        emptyText: noOutputs, showsAll: true, pinned: pinnedCurrent, rowAction: switchOutput))

    public static let output = WidgetDefinition(
        id: "audio.output", title: "Sound Output",
        root: outputMedium,
        summary: "Choose where the Mac plays sound", symbol: "airplayaudio", sizes: [.small, .medium, .large],
        layouts: [
            // The current output; "Change" opens every output.
            .small: .list(ListNode(
                label: "Sound Output", bind: .collection("audio.outputs"), row: outputLine,
                limit: 1, emptyText: noOutputs, showsAll: true, pinned: pinnedCurrent, rowAction: switchOutput)),
            .medium: outputMedium,
            // Every output with its own volume, or where to set it.
            .large: .list(ListNode(
                label: "Sound Output", bind: .collection("audio.outputs"),
                row: .stack(StackNode(axis: .vertical, spacing: .small, children: [
                    outputLine,
                    .stack(StackNode(axis: .horizontal, children: [
                        .slider(SliderNode(label: "Volume", bind: .item("volume"), range: [0, 100], step: 1, format: .percent,
                                           action: ActionRef(op: "audio.setDeviceVolume", params: ["id": .string("$item.id"), "value": .controlValue]))),
                    ], whenItem: "hasVolume")),
                    .stack(StackNode(axis: .horizontal, children: [.badge(BadgeNode(bind: .item("volumeNote")))], whenItem: "volumeNote")),
                ])),
                limit: 20, emptyText: noOutputs, pinned: pinnedCurrent, rowAction: switchOutput)),
        ])

    // MARK: - Apps

    static func appCommand(_ label: String, _ symbol: String, _ command: String) -> UINode {
        .button(ButtonNode(label: label, symbol: symbol, iconOnly: true,
                           action: ActionRef(op: "media.app.command", params: ["app": .string("$item.id"), "command": .string(command)])))
    }

    public static let mediaApps = WidgetDefinition(
        id: "media.apps", title: "Music Apps",
        root: .list(ListNode(bind: .collection("media.apps"),
                             row: .stack(StackNode(axis: .horizontal, children: [
                                 .value(ValueNode(bind: .item("label"), format: .number)),
                                 .badge(BadgeNode(bind: .item("status"))),
                                 appCommand("Play or pause", "playpause.fill", "playPause"),
                             ])),
                             emptyText: "Music or Spotify isn't installed.")),
        summary: "Play or pause Music and Spotify", symbol: "music.note.list", sizes: [.small])

    static func shortcutsList(limit: Int, showsAll: Bool?) -> UINode {
        .list(ListNode(label: showsAll == true ? "Shortcuts" : nil, bind: .collection("shortcuts.list"),
                       row: .stack(StackNode(axis: .horizontal, children: [
                           .value(ValueNode(bind: .item("label"), format: .number)),
                           .button(ButtonNode(label: "Run", symbol: "play.circle", action: ActionRef(op: "shortcuts.run", params: ["name": .string("$item.id")]))),
                       ])),
                       limit: limit, emptyText: "Choose Shortcuts in MacBridge Settings on the Mac.", showsAll: showsAll))
    }

    public static let shortcuts = WidgetDefinition(
        id: "shortcuts.list", title: "Shortcuts",
        root: shortcutsList(limit: 30, showsAll: nil),
        summary: "Run Shortcuts you chose on the Mac", symbol: "square.stack.3d.up", sizes: [.small],
        layouts: [.small: shortcutsList(limit: 2, showsAll: true)])

    public static let launcher = WidgetDefinition(
        id: "apps.launcher", title: "Open Apps",
        root: .list(ListNode(bind: .collection("apps.launchable"), row: .stack(StackNode(axis: .horizontal, children: [
            .value(ValueNode(bind: .item("label"), format: .number)),
            .badge(BadgeNode(bind: .item("status"))),
            .button(ButtonNode(label: "Open", symbol: "arrow.up.forward.app", action: ActionRef(op: "apps.launch", params: ["bundleID": .string("$item.id")]))),
            // Quit only for an app that's running (level 2; older companions show it always).
            .stack(StackNode(axis: .horizontal, children: [
                .button(ButtonNode(label: "Quit", symbol: "xmark.circle", action: ActionRef(op: "processes.quit", params: ["bundleID": .string("$item.id")]))),
            ], whenItem: "running")),
        ])), limit: 30, emptyText: "Choose apps in MacBridge Settings on the Mac.")),
        summary: "Open and quit the apps you chose", symbol: "square.grid.2x2", sizes: [.medium])

    public static let running = WidgetDefinition(
        id: "apps.running", title: "Running Apps",
        root: .list(ListNode(bind: .collection("apps.running"), row: .stack(StackNode(axis: .horizontal, children: [
            .value(ValueNode(bind: .item("label"), format: .number)),
            .button(ButtonNode(label: "Quit", symbol: "xmark.circle", action: ActionRef(op: "processes.quit", params: ["bundleID": .string("$item.id")]))),
        ])), limit: 30, emptyText: "No apps are open.")),
        summary: "Quit apps that are open on the Mac", symbol: "macwindow.on.rectangle", sizes: [.medium])

    public static let all = [media, output, mediaApps, shortcuts, launcher, running]
}
