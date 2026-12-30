import Foundation

// Phase 3: control deck and application actions (docs 4.3, FR-06, FR-07).

extension PermissionID {
    public static let processesRead: PermissionID = "processes.read"
    public static let applicationsLaunch: PermissionID = "applications.launch"
    public static let mediaControl: PermissionID = "media.control"
    public static let shortcutsExecute: PermissionID = "shortcuts.execute"
    public static let processesSignal: PermissionID = "processes.signal"
}

extension OperationID {
    public static let stateSubscribe: OperationID = "state.subscribe"
    /// The current state of some topics, once (no stream): a card coming on screen.
    public static let stateSnapshot: OperationID = "state.snapshot"
    public static let appsLaunch: OperationID = "apps.launch"
    public static let processesQuit: OperationID = "processes.quit"
    public static let audioSetVolume: OperationID = "audio.setVolume"
    public static let audioSetMute: OperationID = "audio.setMute"
    public static let audioSetOutput: OperationID = "audio.setOutput"
    /// The volume of one output, current or not (Sound Output, large).
    public static let audioSetDeviceVolume: OperationID = "audio.setDeviceVolume"
    public static let mediaKey: OperationID = "media.key"
    public static let mediaAppCommand: OperationID = "media.app.command"
    /// The current song's album cover, by the id in `media.artworkID`.
    public static let mediaArtwork: OperationID = "media.artwork"
    /// An app's icon (Open Apps, Running Apps; level 6): `ArtworkRequest`
    /// with the bundle ID as `id`, answered with `Artwork` (a PNG).
    public static let appsIcon: OperationID = "apps.icon"
    public static let shortcutsRun: OperationID = "shortcuts.run"
    public static let grantsRequest: OperationID = "grants.request"
    public static let commandOutcome: OperationID = "command.outcome"
}

// MARK: - State

/// One piece of agent state a widget can bind to (`{"state": "audio.volume"}`).
public enum StateItem: Codable, Sendable, Equatable {
    case number(Double)
    case bool(Bool)
    case text(String)
    case rows([[String: ParamValue]])

    private enum Keys: String, CodingKey { case number, bool, text, rows }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if let v = try c.decodeIfPresent(Double.self, forKey: .number) { self = .number(v) }
        else if let v = try c.decodeIfPresent(Bool.self, forKey: .bool) { self = .bool(v) }
        else if let v = try c.decodeIfPresent(String.self, forKey: .text) { self = .text(v) }
        else if let v = try c.decodeIfPresent([[String: ParamValue]].self, forKey: .rows) { self = .rows(v) }
        else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown state item")) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case let .number(v): try c.encode(v, forKey: .number)
        case let .bool(v): try c.encode(v, forKey: .bool)
        case let .text(v): try c.encode(v, forKey: .text)
        case let .rows(v): try c.encode(v, forKey: .rows)
        }
    }
}

/// `state.subscribe`: the topics to follow ("audio", "apps", "shortcuts", "media").
public struct StateSubscription: BridgeBody {
    public var topics: [String]
    public init(topics: [String]) { self.topics = topics }
}

/// The current state of the subscribed topics, keyed by path ("audio.volume").
/// Every event carries the full current state (newest only, docs 4.8).
public struct StateSnapshot: BridgeBody {
    public var values: [String: StateItem]
    public init(values: [String: StateItem]) { self.values = values }
}

// MARK: - Actions (typed bodies; companions send ActionParams with these fields)

public struct LaunchApp: BridgeBody {
    public var bundleID: String
    public init(bundleID: String) { self.bundleID = bundleID }
}

/// Needs confirmation on the companion (docs 6.7).
public struct QuitApp: ConfirmableBody {
    public var bundleID: String
    public var force: Bool?
    public var confirmed: Bool?
    public init(bundleID: String, force: Bool? = nil, confirmed: Bool? = nil) {
        self.bundleID = bundleID
        self.force = force
        self.confirmed = confirmed
    }
}

/// 0–100, absolute (idempotent).
public struct SetVolume: BridgeBody {
    public var value: Double
    public init(value: Double) { self.value = value }
}

public struct SetMute: BridgeBody {
    public var muted: Bool
    public init(muted: Bool) { self.muted = muted }
}

public struct SetOutput: BridgeBody {
    public var id: String
    public init(id: String) { self.id = id }
}

/// `audio.setDeviceVolume`: 0–100 on the output with this device UID.
public struct SetDeviceVolume: BridgeBody {
    public var id: String
    public var value: Double
    public init(id: String, value: Double) {
        self.id = id
        self.value = value
    }
}

public struct MediaKeyPress: BridgeBody {
    /// "playPause", "next", "previous".
    public var key: String
    public init(key: String) { self.key = key }
}

/// `media.artwork` request: the id from `media.artworkID`; `apps.icon`: a
/// bundle ID from `apps.launchable` or `apps.running`.
public struct ArtworkRequest: BridgeBody {
    public var id: String
    public init(id: String) { self.id = id }
}

/// `media.artwork` answer: a JPEG of at most `maxBytes`, 240 px or less.
/// `apps.icon` answer: a PNG (transparent), 96 px; `jpeg` holds it all the same.
public struct Artwork: BridgeBody {
    public static let maxBytes = 64 * 1024
    public var id: String
    public var jpeg: Data
    public init(id: String, jpeg: Data) {
        self.id = id
        self.jpeg = jpeg
    }
}

public struct MediaAppCommand: BridgeBody {
    /// Bundle ID of Music or Spotify.
    public var app: String
    /// "playPause", "next", "previous", or "open" (opens the app without
    /// playing; Now Playing's Open Music).
    public var command: String
    public init(app: String, command: String) {
        self.app = app
        self.command = command
    }
}

/// Runs a Shortcut the Mac user listed; no free text goes in (docs 6.7).
public struct RunShortcut: BridgeBody {
    public var name: String
    public init(name: String) { self.name = name }
}

/// Asks the Mac user for a permission (docs 6.6).
public struct GrantRequest: BridgeBody {
    public var permission: PermissionID
    public init(permission: PermissionID) { self.permission = permission }
}

/// `command.outcome`: what happened to a command sent with this key (docs 4.7).
public struct CommandOutcomeQuery: BridgeBody {
    public var idem: UUID
    public init(idem: UUID) { self.idem = idem }
}

public struct CommandOutcome: BridgeBody {
    /// "succeeded", "failed" or "unknown" (not seen by this agent instance).
    public var status: String
    public var error: WireError?
    public init(status: String, error: WireError? = nil) {
        self.status = status
        self.error = error
    }
}

// MARK: - Phase 5: developer dashboard (FR-08)

extension PermissionID {
    public static let developerStatusRead: PermissionID = "developer.status.read"
    /// Boot and shut down simulators (Medium).
    public static let developerControl: PermissionID = "developer.control"
}

extension OperationID {
    public static let simulatorBoot: OperationID = "developer.simulators.boot"
    public static let simulatorShutdown: OperationID = "developer.simulators.shutdown"
}

public struct SimulatorAction: BridgeBody {
    public var udid: String
    public init(udid: String) { self.udid = udid }
}

// MARK: - Running Servers and Bluetooth (2026-12-29)

extension OperationID {
    /// Stops a dev server (SIGTERM), after the native confirmation.
    public static let serversStop: OperationID = "servers.stop"
    /// Stops a dev server and runs its command again in a new Terminal window.
    public static let serversRestart: OperationID = "servers.restart"
    public static let bluetoothConnect: OperationID = "bluetooth.connect"
    /// Headphones, speakers and other devices that aren't input.
    public static let bluetoothDisconnect: OperationID = "bluetooth.disconnect"
    /// Keyboards, mice and trackpads: asks first (the Mac may be left without input).
    public static let bluetoothDisconnectInput: OperationID = "bluetooth.disconnectInput"
}

/// A row of `servers.list`: `id` is "pid:start time", so a reused PID never
/// stops another process.
public struct ServerRef: ConfirmableBody {
    public var id: String
    public var confirmed: Bool?
    public init(id: String, confirmed: Bool? = nil) {
        self.id = id
        self.confirmed = confirmed
    }
}

/// A paired Bluetooth device by its address ("aa-bb-cc-dd-ee-ff").
public struct BluetoothDeviceRef: ConfirmableBody {
    public var address: String
    public var confirmed: Bool?
    public init(address: String, confirmed: Bool? = nil) {
        self.address = address
        self.confirmed = confirmed
    }
}

// MARK: - Mac Lock (2026-12-29)

extension PermissionID {
    /// Lock the Mac, wake its screen and keep it awake (Low: nothing is lost,
    /// unlocking stays with Touch ID, Apple Watch or the password).
    public static let systemPower: PermissionID = "system.power"
}

extension OperationID {
    /// Locks the screen now (no confirmation; it's what the person wants).
    public static let systemLock: OperationID = "system.lock"
    /// Turns the screen on, so the person can unlock with Touch ID or Apple Watch.
    public static let systemWake: OperationID = "system.wake"
    /// Keeps the Mac from sleeping, or stops doing so.
    public static let systemKeepAwake: OperationID = "system.keepAwake"
}

/// `system.keepAwake`: `on`, and for how long in minutes as text ("60",
/// "180"; "0" or missing: until turned off), a picker option's value.
public struct KeepAwakeRequest: BridgeBody {
    public var on: Bool
    public var duration: String?
    public init(on: Bool, duration: String? = nil) {
        self.on = on
        self.duration = duration
    }

    /// Nil: until turned off.
    public var minutes: Int? {
        guard let duration, let minutes = Int(duration.trimmingCharacters(in: .whitespaces)), minutes > 0 else { return nil }
        return min(minutes, 24 * 60)
    }
}
