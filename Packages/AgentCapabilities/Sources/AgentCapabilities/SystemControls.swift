import Foundation
import BridgeProtocol

/// Why a control couldn't run, mapped to wire errors by the handler.
public enum ControlError: Error, Sendable, Equatable {
    case osPermissionRequired(String)   // Accessibility, Automation
    case unsupported(String)
    case notFound(String)
    case failed(String)
}

public enum MediaKey: String, Sendable, CaseIterable {
    case playPause, next, previous
}

/// What kind of output a device is, for its symbol and the line under its
/// name in Sound Output ("Built-in", "Bluetooth", "HDMI").
public enum AudioOutputKind: String, Sendable, Equatable, CaseIterable {
    case builtInSpeakers, headphones, bluetooth, airPlay, display, usb, virtual, other

    /// SF Symbol for the row.
    public var symbol: String {
        switch self {
        case .builtInSpeakers: "desktopcomputer"
        case .headphones: "headphones"
        case .bluetooth, .usb, .other, .virtual: "hifispeaker"
        case .airPlay: "airplayaudio"
        case .display: "display"
        }
    }
}

public struct AudioOutput: Sendable, Equatable {
    public var id: String               // the device UID
    public var name: String
    public var kind: AudioOutputKind
    /// The line under the name: "Built-in", "Bluetooth", "HDMI", "USB"…
    public var detail: String
    /// The Mac can set this output's volume (many HDMI and some USB outputs can't).
    public var hasVolume: Bool
    /// 0–100 when `hasVolume`.
    public var volume: Double?

    public init(id: String, name: String, kind: AudioOutputKind = .other, detail: String = "",
                hasVolume: Bool = false, volume: Double? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.detail = detail
        self.hasVolume = hasVolume
        self.volume = volume
    }

    public var symbol: String { kind.symbol }

    /// The sentence shown instead of a slider when the Mac can't set the volume.
    public var volumeNote: String { "Volume is set on \(name)" }

    /// The kind and detail line from Core Audio's transport type
    /// (`kAudioDevicePropertyTransportType`) and, for built-in devices, the
    /// selected data source (`kAudioDevicePropertyDataSource`: headphones
    /// plugged into the jack). Pure, so it can be tested without hardware.
    public static func describe(transport: UInt32, dataSource: UInt32?) -> (kind: AudioOutputKind, detail: String) {
        switch transport {
        case fourCC("bltn"):
            // 'hdpn' is the headphone jack's data source; 'ispk' the speakers.
            if dataSource == fourCC("hdpn") { return (.headphones, "Headphones") }
            return (.builtInSpeakers, "Built-in")
        case fourCC("blue"), fourCC("blea"): return (.bluetooth, "Bluetooth")
        case fourCC("airp"): return (.airPlay, "AirPlay")
        case fourCC("hdmi"): return (.display, "HDMI")
        case fourCC("dprt"): return (.display, "DisplayPort")
        case fourCC("thun"): return (.display, "Thunderbolt")
        case fourCC("usb "): return (.usb, "USB")
        case fourCC("1394"): return (.other, "FireWire")
        case fourCC("pci "): return (.other, "PCI")
        case fourCC("virt"), fourCC("grup"): return (.virtual, "Virtual")
        case fourCC("cont"): return (.airPlay, "Continuity")
        default: return (.other, "Other")
        }
    }

    /// A Core Audio four-character code.
    public static func fourCC(_ text: String) -> UInt32 {
        text.utf8.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    /// The `audio.outputs` row (Sound Output). `id` and `label` stay for the
    /// level-1 output picker.
    public func row(currentID: String?) -> [String: ParamValue] {
        let current = id == currentID
        var row: [String: ParamValue] = [
            "id": .string(id), "label": .string(name), "detail": .string(detail), "kind": .string(kind.rawValue),
            "symbol": .string(symbol), "isCurrent": .bool(current), "hasVolume": .bool(hasVolume),
            "status": .string(current ? "Playing here" : ""),
        ]
        if hasVolume, let volume {
            row["volume"] = .number(volume.rounded())
            row["volumeNote"] = .string("")
        } else {
            row["volumeNote"] = .string(volumeNote)
        }
        return row
    }
}

/// What is playing in Music or Spotify (read with AppleScript, only from an
/// app that is already running).
public struct NowPlaying: Sendable, Equatable {
    public var title: String
    public var artist: String
    /// Bundle ID of the app playing.
    public var app: String
    public var playing: Bool
    public var album: String
    public init(title: String, artist: String, app: String, playing: Bool, album: String = "") {
        self.title = title
        self.artist = artist
        self.app = app
        self.playing = playing
        self.album = album
    }

    /// Names the song's album cover (`media.artworkID`): the same for the
    /// same song, so the cover is fetched once.
    public var artworkKey: String { Self.key(title: title, album: album) }

    static func key(title: String, album: String) -> String {
        // FNV-1a: stable across launches, unlike `hashValue`.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in "\(title)\u{1F}\(album)".utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }
}

/// The current song's album cover from the system Now Playing.
public struct NowPlayingArtwork: Sendable, Equatable {
    public var title: String
    public var artist: String
    public var album: String
    /// A JPEG of at most 240 px and `Artwork.maxBytes`.
    public var jpeg: Data
    public init(title: String, artist: String, album: String, jpeg: Data) {
        self.title = title
        self.artist = artist
        self.album = album
        self.jpeg = jpeg
    }

    public var key: String { NowPlaying.key(title: title, album: album) }
}

/// The current output and what it supports (S7 finding 1: many outputs
/// have only per-channel volume, some none at all).
public struct AudioState: Sendable, Equatable {
    public var volume: Double?          // 0–100; nil: no software volume
    public var muted: Bool?             // nil: no software mute
    public var outputID: String?
    public var outputs: [AudioOutput]
    public init(volume: Double?, muted: Bool?, outputID: String?, outputs: [AudioOutput]) {
        self.volume = volume
        self.muted = muted
        self.outputID = outputID
        self.outputs = outputs
    }
}

public struct RunningApp: Sendable, Equatable {
    public var bundleID: String
    public var name: String
    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

// What the agent can do to the Mac: the narrow adapters of docs 4.7 step 9,
// one per area, so a caller asks only for what it uses.

public protocol AudioControlling: Sendable {
    func audioState() -> AudioState
    func setVolume(_ percent: Double) throws(ControlError)
    func setMute(_ muted: Bool) throws(ControlError)
    func setOutput(_ id: String) throws(ControlError)
    /// Sets one output's volume (0–100), current or not.
    func setDeviceVolume(_ id: String, _ percent: Double) throws(ControlError)
}

public protocol MediaControlling: Sendable {
    /// Media keys need the Accessibility permission.
    var accessibilityTrusted: Bool { get }
    /// Asks macOS to show its Accessibility prompt (at most once per launch).
    func requestAccessibility()
    func press(_ key: MediaKey) throws(ControlError)
    func mediaAppCommand(bundleID: String, command: MediaKey) async throws(ControlError)
    /// The song in Music or Spotify, asking only apps that are running; nil when neither plays one.
    func nowPlaying() async -> NowPlaying?
    /// The current song's album cover (system Now Playing only).
    func nowPlayingArtwork() async -> NowPlayingArtwork?
}

public protocol AppControlling: Sendable {
    func appName(bundleID: String) -> String?
    func isInstalled(bundleID: String) -> Bool
    func launch(bundleID: String) async throws(ControlError)
    /// Regular (Dock) apps only.
    func runningApps() -> [RunningApp]
    /// True while an app with this bundle ID runs.
    func isRunning(bundleID: String) -> Bool
    /// The app's icon as a 96 px PNG (Open Apps, Running Apps), nil when
    /// the app isn't installed.
    func appIcon(bundleID: String) -> Data?
    func quit(bundleID: String, force: Bool) throws(ControlError)
}

public protocol ShortcutRunning: Sendable {
    func shortcutNames() async -> [String]
    func runShortcut(_ name: String) async throws(ControlError)
}

public protocol ControlChangeReporting: Sendable {
    /// Fires when audio devices, volume or running apps change.
    var changes: AsyncStream<Void> { get }
}

/// Everything the control deck uses. `MacSystemControls` is the real one;
/// tests use `FakeSystemControls`.
public typealias SystemControls = AudioControlling & MediaControlling & AppControlling & ShortcutRunning & ControlChangeReporting

/// For tests and previews: records what was asked.
public final class FakeSystemControls: SystemControls, @unchecked Sendable {
    private let lock = NSLock()
    private var state: AudioState
    private var apps: [RunningApp]
    private var installed: Set<String>
    private var log: [String] = []
    public var accessibilityTrusted: Bool
    public var shortcuts: [String]
    public var playing: NowPlaying?
    public let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    public init(audio: AudioState = AudioState(volume: 50, muted: false, outputID: "speakers",
                                               outputs: [AudioOutput(id: "speakers", name: "Speakers", kind: .builtInSpeakers, detail: "Built-in", hasVolume: true, volume: 50),
                                                         AudioOutput(id: "buds", name: "Headphones", kind: .bluetooth, detail: "Bluetooth", hasVolume: true, volume: 30)]),
                running: [RunningApp] = [RunningApp(bundleID: "com.apple.Safari", name: "Safari")],
                installed: Set<String> = ["com.apple.Safari", "com.apple.Music", "com.apple.Notes"],
                accessibilityTrusted: Bool = true, shortcuts: [String] = ["Start focus", "Dim lights"]) {
        state = audio
        apps = running
        self.installed = installed
        self.accessibilityTrusted = accessibilityTrusted
        self.shortcuts = shortcuts
        (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    }

    public var calls: [String] { lock.withLock { log } }
    private func record(_ call: String) { lock.withLock { log.append(call) } }

    public func audioState() -> AudioState { lock.withLock { state } }

    public func setVolume(_ percent: Double) throws(ControlError) {
        guard lock.withLock({ state.volume }) != nil else { throw .unsupported("no software volume") }
        lock.withLock { state.volume = percent }
        record("volume \(Int(percent))")
        continuation.yield()
    }

    public func setMute(_ muted: Bool) throws(ControlError) {
        lock.withLock { state.muted = muted }
        record("mute \(muted)")
        continuation.yield()
    }

    public func setOutput(_ id: String) throws(ControlError) {
        guard lock.withLock({ state.outputs.contains { $0.id == id } }) else { throw .notFound(id) }
        lock.withLock { state.outputID = id }
        record("output \(id)")
        continuation.yield()
    }

    public func setDeviceVolume(_ id: String, _ percent: Double) throws(ControlError) {
        guard let index = lock.withLock({ state.outputs.firstIndex { $0.id == id } }) else { throw .notFound(id) }
        guard lock.withLock({ state.outputs[index].hasVolume }) else { throw .unsupported("no software volume") }
        lock.withLock {
            state.outputs[index].volume = percent
            if state.outputID == id { state.volume = percent }
        }
        record("device volume \(id) \(Int(percent))")
        continuation.yield()
    }

    public func press(_ key: MediaKey) throws(ControlError) {
        guard accessibilityTrusted else { throw .osPermissionRequired("Accessibility") }
        record("key \(key.rawValue)")
    }

    public func appName(bundleID: String) -> String? {
        installed.contains(bundleID) ? bundleID.split(separator: ".").last.map(String.init) : nil
    }

    public func launch(bundleID: String) async throws(ControlError) {
        guard installed.contains(bundleID) else { throw .notFound(bundleID) }
        lock.withLock {
            if !apps.contains(where: { $0.bundleID == bundleID }) { apps.append(RunningApp(bundleID: bundleID, name: appName(bundleID: bundleID) ?? bundleID)) }
        }
        record("launch \(bundleID)")
        continuation.yield()
    }

    public func runningApps() -> [RunningApp] { lock.withLock { apps } }

    public func quit(bundleID: String, force: Bool) throws(ControlError) {
        guard lock.withLock({ apps.contains { $0.bundleID == bundleID } }) else { throw .notFound(bundleID) }
        lock.withLock { apps.removeAll { $0.bundleID == bundleID } }
        record("quit \(bundleID) force=\(force)")
        continuation.yield()
    }

    public func isInstalled(bundleID: String) -> Bool { installed.contains(bundleID) }

    public func mediaAppCommand(bundleID: String, command: MediaKey) async throws(ControlError) {
        guard installed.contains(bundleID) else { throw .unsupported(bundleID) }
        record("app \(bundleID) \(command.rawValue)")
    }

    public func nowPlaying() async -> NowPlaying? { playing }

    public func shortcutNames() async -> [String] { shortcuts }

    public func runShortcut(_ name: String) async throws(ControlError) {
        guard shortcuts.contains(name) else { throw .notFound(name) }
        record("shortcut \(name)")
    }
}

extension MediaControlling {
    public func nowPlayingArtwork() async -> NowPlayingArtwork? { nil }
    public func requestAccessibility() {}
}

extension AppControlling {
    public func appIcon(bundleID: String) -> Data? { nil }
    public func isRunning(bundleID: String) -> Bool { runningApps().contains { $0.bundleID == bundleID } }
}
