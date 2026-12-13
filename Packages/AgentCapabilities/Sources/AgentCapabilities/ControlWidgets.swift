import BridgeProtocol

/// The control deck's widgets (FR-07) in the agent's catalog, drawn by
/// renderer level 1. They bind to `state.subscribe` paths.
public enum ControlWidgets {
    static func keyButton(_ label: String, _ symbol: String, _ key: String) -> UINode {
        .button(ButtonNode(label: label, symbol: symbol, iconOnly: true, action: ActionRef(op: "media.key", params: ["key": .string(key)])))
    }

    public static let media = WidgetDefinition(
        id: "media.controls", title: "Media",
        root: .stack(StackNode(axis: .vertical, spacing: .medium, children: [
            .stack(StackNode(axis: .horizontal, spacing: .large, children: [
                keyButton("Previous", "backward.fill", "previous"),
                keyButton("Play or pause", "playpause.fill", "playPause"),
                keyButton("Next", "forward.fill", "next"),
            ])),
            .slider(SliderNode(label: "Volume", bind: .state("audio.volume"), range: [0, 100], step: 1, format: .percent,
                               action: ActionRef(op: "audio.setVolume", params: ["value": .controlValue]))),
            .toggle(ToggleNode(label: "Mute", bind: .state("audio.muted"), action: ActionRef(op: "audio.setMute", params: ["muted": .controlValue]))),
            .picker(PickerNode(label: "Output", bind: .state("audio.output"), options: .state("audio.outputs"),
                               action: ActionRef(op: "audio.setOutput", params: ["id": .controlValue]))),
        ])))

    static func appCommand(_ label: String, _ symbol: String, _ command: String) -> UINode {
        .button(ButtonNode(label: label, symbol: symbol, iconOnly: true,
                           action: ActionRef(op: "media.app.command", params: ["app": .string("$item.id"), "command": .string(command)])))
    }

    public static let mediaApps = WidgetDefinition(
        id: "media.apps", title: "Music apps",
        root: .list(ListNode(bind: .collection("media.apps"),
                             row: .stack(StackNode(axis: .horizontal, children: [
                                 .value(ValueNode(bind: .item("label"), format: .number)),
                                 appCommand("Previous track", "backward.fill", "previous"),
                                 appCommand("Play or pause", "playpause.fill", "playPause"),
                                 appCommand("Next track", "forward.fill", "next"),
                             ])),
                             emptyText: "Music or Spotify isn't installed.")))

    public static let launcher = WidgetDefinition(
        id: "apps.launcher", title: "Open apps",
        root: .list(ListNode(bind: .collection("apps.launchable"), row: .stack(StackNode(axis: .horizontal, children: [
            .value(ValueNode(bind: .item("label"), format: .number)),
            .button(ButtonNode(label: "Open", symbol: "arrow.up.forward.app", action: ActionRef(op: "apps.launch", params: ["bundleID": .string("$item.id")]))),
        ])), limit: 30, emptyText: "Choose apps in MacBridge Settings on the Mac.")))

    public static let running = WidgetDefinition(
        id: "apps.running", title: "Running apps",
        root: .list(ListNode(bind: .collection("apps.running"), row: .stack(StackNode(axis: .horizontal, children: [
            .value(ValueNode(bind: .item("label"), format: .number)),
            .button(ButtonNode(label: "Quit", symbol: "xmark.circle", action: ActionRef(op: "processes.quit", params: ["bundleID": .string("$item.id")]))),
        ])), limit: 30, emptyText: "No apps are open.")))

    public static let shortcuts = WidgetDefinition(
        id: "shortcuts.list", title: "Shortcuts",
        root: .list(ListNode(bind: .collection("shortcuts.list"), row: .stack(StackNode(axis: .horizontal, children: [
            .value(ValueNode(bind: .item("label"), format: .number)),
            .button(ButtonNode(label: "Run", symbol: "play.circle", action: ActionRef(op: "shortcuts.run", params: ["name": .string("$item.id")]))),
        ])), limit: 30, emptyText: "Choose Shortcuts in MacBridge Settings on the Mac.")))

    public static let all = [media, mediaApps, launcher, running, shortcuts]
}
