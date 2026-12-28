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

    // MARK: Now Playing, level 3 (design WMedia, D11Playing, S24)

    static func when(_ key: String, _ value: ParamValue, axis: Axis = .horizontal, spacing: Spacing? = nil,
                     _ children: [UINode]) -> UINode {
        .stack(StackNode(axis: axis, spacing: spacing, children: children, whenState: ConfigCondition(key: key, equals: value)))
    }

    /// `expect`: the state the key leads to, shown on the iPhone at once (level 6).
    static func glassKey(_ label: String, _ symbol: String, _ key: String, prominent: Bool = false, disabled: Bool = false,
                         expect: [String: ParamValue]? = nil) -> UINode {
        .button(ButtonNode(label: label, symbol: symbol, iconOnly: true,
                           action: ActionRef(op: "media.key", params: ["key": .string(key)], expect: expect),
                           style: prominent ? .glassProminent : .glass, disabled: disabled ? true : nil))
    }

    /// The title and artist, scrolling when long; "Not playing" and the
    /// reason when there is no song.
    static let songLines: UINode = .stack(StackNode(axis: .vertical, spacing: .small, children: [
        when("media.hasSong", .bool(true), axis: .vertical, spacing: .small, [
            .value(ValueNode(bind: .state("media.title"), format: .number, style: .headline, marquee: true)),
            .value(ValueNode(bind: .state("media.artist"), format: .number, style: .body, marquee: true)),
        ]),
        when("media.hasSong", .bool(false), axis: .vertical, spacing: .small, [
            .text(TextNode(text: "Not playing", style: .headline)),
            .value(ValueNode(bind: .state("media.status"), format: .number, style: .footnote)),
        ]),
    ]))

    /// Previous, Play or Pause (tinted), Next while there is a song; the
    /// skips dimmed when the player is open but silent; Open Music when no
    /// player is open (left out if the Mac can't open Music).
    static let mediaButtons: UINode = .stack(StackNode(axis: .horizontal, spacing: .small, children: [
        when("media.hasSong", .bool(true), spacing: .small, [
            glassKey("Previous", "backward.fill", "previous"),
            // Play and Pause swap at once; the Mac's state follows (or 4 s undo it).
            when("media.playing", .bool(true), [glassKey("Pause", "pause.fill", "playPause", prominent: true,
                                                         expect: ["media.playing": .bool(false), "media.state": .string("paused")])]),
            when("media.playing", .bool(false), [glassKey("Play", "play.fill", "playPause", prominent: true,
                                                          expect: ["media.playing": .bool(true), "media.state": .string("playing")])]),
            glassKey("Next", "forward.fill", "next"),
        ]),
        when("media.state", .string("ready"), spacing: .small, [
            glassKey("Previous", "backward.fill", "previous", disabled: true),
            glassKey("Play", "play.fill", "playPause", prominent: true),
            glassKey("Next", "forward.fill", "next", disabled: true),
        ]),
        when("media.state", .string("closed"), [
            when("media.canOpen", .bool(true), [
                .button(ButtonNode(label: "Open Music",
                                   action: ActionRef(op: "media.app.command",
                                                     params: ["app": .string(ControlsHandler.musicApp), "command": .string("open")],
                                                     failureText: "Couldn’t open Music."),
                                   role: .standard, progressLabel: "Opening Music…")),
            ]),
        ]),
    ]))

    static let artwork: UINode = .artwork(ArtworkNode(bind: .state("media.artworkID"), op: "media.artwork", placeholder: "music.note",
                                                      label: "Album cover", labelBind: .state("media.title"), size: 60))

    /// Round Mute, then the slider with a speaker after it.
    static let volumeRow: UINode = .list(ListNode(
        bind: .collection("audio.volumeControl"),
        row: .stack(StackNode(axis: .horizontal, children: [
            .toggle(ToggleNode(label: "Mute", bind: .item("muted"), action: ActionRef(op: "audio.setMute", params: ["muted": .controlValue]),
                               symbol: "speaker.wave.2.fill", onSymbol: "speaker.slash.fill", iconOnly: true)),
            .slider(SliderNode(label: "Volume", bind: .item("volume"), range: [0, 100], step: 1, format: .percent,
                               action: ActionRef(op: "audio.setVolume", params: ["value": .controlValue]), symbol: "speaker.wave.3.fill")),
        ])),
        limit: 1, emptyText: ""))

    /// "Volume is set on Wall Display" with a speaker, for outputs without volume.
    static let volumeFixed: UINode = .list(ListNode(
        bind: .collection("audio.volumeNote"),
        row: .stack(StackNode(axis: .horizontal, spacing: .small, children: [
            .symbol(SymbolNode(name: "hifispeaker", label: "")),
            .badge(BadgeNode(bind: .item("label"))),
        ])),
        limit: 1, emptyText: ""))

    static let playingMedium: UINode = .stack(StackNode(axis: .vertical, spacing: .medium, children: [
        // The buttons at the trailing edge, also beside the short "Not
        // playing" text (level 6 `spread`; older companions draw them after the text).
        .stack(StackNode(axis: .horizontal, spacing: .medium, children: [artwork, songLines, mediaButtons], spread: true)),
        volumeRow, volumeFixed,
    ]))

    static let playingSmall: UINode = .stack(StackNode(axis: .vertical, spacing: .medium, children: [songLines, mediaButtons]))

    public static let media = WidgetDefinition(
        id: "media.controls", minRendererLevel: 3, title: "Now Playing",
        root: playingMedium,
        fallback: nowPlayingMedium,
        summary: "Play, skip, volume and mute", symbol: "music.note", sizes: [.small, .medium],
        layouts: [
            .small: playingSmall,
            .medium: playingMedium,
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

    static let switchOutput = ActionRef(op: "audio.setOutput", params: ["id": .string("$item.id")], failureText: "Couldn’t switch to {label}.")

    static let outputMedium: UINode = .list(ListNode(
        label: "Sound Output", bind: .collection("audio.outputs"), row: outputLine, limit: 3,
        emptyText: noOutputs, showsAll: true, pinned: pinnedCurrent, rowAction: switchOutput))

    public static let output = WidgetDefinition(
        id: "audio.output", title: "Sound Output",
        root: outputMedium,
        // No large (2026-12-26): only CPU, Network, Simulators and Running Apps come large.
        summary: "Choose where the Mac plays sound", symbol: "airplayaudio", sizes: [.small, .medium],
        layouts: [
            // The current output; "Change" opens every output.
            .small: .list(ListNode(
                label: "Sound Output", bind: .collection("audio.outputs"), row: outputLine,
                limit: 1, emptyText: noOutputs, showsAll: true, pinned: pinnedCurrent, rowAction: switchOutput)),
            .medium: outputMedium,
        ])

    // MARK: - Apps

    /// One Quit and one Open for every app list: what they do and what the
    /// iPhone says about it is decided here, not on the iPhone (level 7).
    static let quitButton: UINode = .button(ButtonNode(
        label: "Quit", symbol: "xmark.circle",
        action: ActionRef(op: "processes.quit", params: ["bundleID": .string("$item.id")], failureText: "Couldn’t quit {label}."),
        role: .destructive, progressLabel: "Quitting…"))

    static let openButton: UINode = .button(ButtonNode(
        label: "Open", symbol: "arrow.up.forward.app",
        action: ActionRef(op: "apps.launch", params: ["bundleID": .string("$item.id")], failureText: "Couldn’t open {label}."),
        role: .standard, progressLabel: "Opening…"))

    static func appCommand(_ label: String, _ symbol: String, _ command: String) -> UINode {
        .button(ButtonNode(label: label, symbol: symbol, iconOnly: true,
                           action: ActionRef(op: "media.app.command", params: ["app": .string("$item.id"), "command": .string(command)],
                                             failureText: "Couldn’t control {label}."),
                           role: .standard, progressLabel: "Sending…"))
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
                           .button(ButtonNode(label: "Run", symbol: "play.circle",
                                              action: ActionRef(op: "shortcuts.run", params: ["name": .string("$item.id")], failureText: "Couldn’t run “{label}”."),
                                              role: .standard, progressLabel: "Running…")),
                       ])),
                       limit: limit, emptyText: "Choose Shortcuts in MacBridge Settings on the Mac.", showsAll: showsAll))
    }

    public static let shortcuts = WidgetDefinition(
        id: "shortcuts.list", title: "Shortcuts",
        root: shortcutsList(limit: 30, showsAll: nil),
        summary: "Run Shortcuts you chose on the Mac", symbol: "square.stack.3d.up", sizes: [.small],
        layouts: [.small: shortcutsList(limit: 2, showsAll: true)])

    /// The app's icon before its name (level 6), from `apps.icon`.
    static let appIcon: UINode = .artwork(ArtworkNode(bind: .item("id"), op: OperationID.appsIcon.rawValue, placeholder: "app.dashed",
                                                      label: "App icon", size: 30, icon: true))

    /// One button: Open while the app is closed, Quit while it runs (level 2;
    /// older companions show both).
    static func launcherRow(icon: Bool) -> UINode {
        .stack(StackNode(axis: .horizontal, children: (icon ? [appIcon] : []) + [
            .value(ValueNode(bind: .item("label"), format: .number)),
            .badge(BadgeNode(bind: .item("status"))),
            .stack(StackNode(axis: .horizontal, children: [
                openButton,
            ], whenItem: "notRunning")),
            .stack(StackNode(axis: .horizontal, children: [
                quitButton,
            ], whenItem: "running")),
        ]))
    }

    static func launcherList(icon: Bool) -> UINode {
        .list(ListNode(bind: .collection("apps.launchable"), row: launcherRow(icon: icon), limit: 30,
                       emptyText: "Choose apps in MacBridge Settings on the Mac."))
    }

    public static let launcher = WidgetDefinition(
        id: "apps.launcher", minRendererLevel: 6, title: "Open Apps",
        root: launcherList(icon: true),
        // Companions before level 6: the rows without icons.
        fallback: launcherList(icon: false),
        summary: "Open and quit the apps you chose", symbol: "square.grid.2x2", sizes: [.medium])

    static func runningRow(icon: Bool) -> UINode {
        .stack(StackNode(axis: .horizontal, children: (icon ? [appIcon] : []) + [
            .value(ValueNode(bind: .item("label"), format: .number)),
            quitButton,
        ]))
    }

    /// Medium shows 4 apps and Large 9; "All N" opens the rest.
    static func runningList(limit: Int) -> UINode {
        .list(ListNode(label: "Running Apps", bind: .collection("apps.running"), row: runningRow(icon: true), limit: limit,
                       emptyText: "No apps are open.", showsAll: true))
    }

    public static let running = WidgetDefinition(
        id: "apps.running", minRendererLevel: 6, title: "Running Apps",
        root: .list(ListNode(bind: .collection("apps.running"), row: runningRow(icon: true), limit: 30, emptyText: "No apps are open.")),
        // Companions before level 6: the rows without icons.
        fallback: .list(ListNode(bind: .collection("apps.running"), row: runningRow(icon: false), limit: 30, emptyText: "No apps are open.")),
        summary: "Quit apps that are open on the Mac", symbol: "macwindow.on.rectangle", sizes: [.medium, .large],
        layouts: [.medium: runningList(limit: 4), .large: runningList(limit: 9)])

    public static let all = [media, output, mediaApps, shortcuts, launcher, running]
}
