import AppKit
import ApplicationServices
import CoreAudio
import Foundation

/// The real Mac (ADR-017, spike S7). Public APIs, except the system Now
/// Playing, read through Apple's perl (`SystemNowPlaying`).
public final class MacSystemControls: SystemControls, @unchecked Sendable {
    public let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    private let lock = NSLock()
    private var listenedDevice: AudioObjectID = 0
    private var observers: [NSObjectProtocol] = []
    private let audioQueue = DispatchQueue(label: "macbridge.audio")
    /// The menu bar's Now Playing (any app or browser); nil outside the app bundle.
    private let systemNowPlaying: SystemNowPlaying?
    /// Whether the last system Now Playing reading worked, so changes log once.
    private var systemNowPlayingWorks: Bool?
    /// The Accessibility prompt was shown this launch.
    private var accessibilityAsked = false

    public init(systemNowPlaying: SystemNowPlaying? = .bundled()) {
        self.systemNowPlaying = systemNowPlaying
        (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [continuation] _ in continuation.yield() })
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            let status = AudioObjectAddPropertyListenerBlock(system, &address, audioQueue) { [weak self] _, _ in
                self?.listenToDefaultDevice()
                self?.continuation.yield()
            }
            if status != noErr {
                Log.controls.error("Couldn't watch audio devices (selector \(selector, privacy: .public)): OSStatus \(status, privacy: .public)")
            }
        }
        listenToDefaultDevice()
    }

    deinit {
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        continuation.finish()
    }

    // MARK: - Audio

    public func audioState() -> AudioState {
        let device = Self.defaultOutput()
        let outputs = Self.outputDevices()
        return AudioState(volume: device.flatMap(Self.volume), muted: device.flatMap(Self.mute),
                          outputID: device.flatMap(Self.uid), outputs: outputs)
    }

    public func setVolume(_ percent: Double) throws(ControlError) {
        guard let device = Self.defaultOutput() else { throw .unsupported("No audio output.") }
        try Self.setVolume(percent, on: device, name: Self.string(device, kAudioObjectPropertyName))
    }

    public func setDeviceVolume(_ id: String, _ percent: Double) throws(ControlError) {
        guard let device = Self.allDevices().first(where: { Self.uid($0) == id }) else { throw .notFound("That output isn't available.") }
        try Self.setVolume(percent, on: device, name: Self.string(device, kAudioObjectPropertyName))
    }

    private static func setVolume(_ percent: Double, on device: AudioObjectID, name: String?) throws(ControlError) {
        let scalar = Float32(min(max(percent / 100, 0), 1))
        let elements = volumeElements(device)
        guard !elements.isEmpty else {
            throw .unsupported(name.map { "Volume is set on \($0)." } ?? "This output has no software volume.")
        }
        for element in elements {
            guard set(device, kAudioDevicePropertyVolumeScalar, element: element, scalar) else {
                Log.controls.error("Setting the volume failed on device \(device, privacy: .public), element \(element, privacy: .public)")
                throw .failed("The volume couldn't be set.")
            }
        }
    }

    /// S7 finding 1: the main element if it can be set, else each channel.
    static func volumeElements(_ device: AudioObjectID) -> [AudioObjectPropertyElement] {
        settable(device, kAudioDevicePropertyVolumeScalar, element: kAudioObjectPropertyElementMain)
            ? [kAudioObjectPropertyElementMain]
            : [1, 2].filter { settable(device, kAudioDevicePropertyVolumeScalar, element: $0) }
    }

    public func setMute(_ muted: Bool) throws(ControlError) {
        guard let device = Self.defaultOutput(), Self.settable(device, kAudioDevicePropertyMute, element: kAudioObjectPropertyElementMain) else {
            throw .unsupported("This output can't be muted.")
        }
        guard Self.set(device, kAudioDevicePropertyMute, element: kAudioObjectPropertyElementMain, UInt32(muted ? 1 : 0)) else {
            Log.controls.error("Setting mute failed on device \(device, privacy: .public)")
            throw .failed("Mute couldn't be changed.")
        }
    }

    public func setOutput(_ id: String) throws(ControlError) {
        guard let device = Self.allDevices().first(where: { Self.uid($0) == id }) else { throw .notFound("That output isn't available.") }
        var value = device
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &value)
        guard status == noErr else {
            Log.controls.error("Changing the default output failed: OSStatus \(status, privacy: .public)")
            throw .failed("Couldn’t switch. Is it on?")
        }
    }

    /// Volume and mute changes on the current output publish state too.
    private func listenToDefaultDevice() {
        guard let device = Self.defaultOutput() else { return }
        let changed = lock.withLock { () -> Bool in
            defer { listenedDevice = device }
            return listenedDevice != device
        }
        guard changed else { return }
        Log.controls.info("Watching volume and mute of audio device \(device, privacy: .public)")
        for (selector, element) in [(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyElementMain), (kAudioDevicePropertyVolumeScalar, AudioObjectPropertyElement(1)),
                                    (kAudioDevicePropertyMute, kAudioObjectPropertyElementMain)] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
            guard AudioObjectHasProperty(device, &address) else { continue }
            let status = AudioObjectAddPropertyListenerBlock(device, &address, audioQueue) { [weak self] _, _ in self?.continuation.yield() }
            if status != noErr {
                Log.controls.error("Couldn't watch audio device \(device, privacy: .public) (selector \(selector, privacy: .public)): OSStatus \(status, privacy: .public)")
            }
        }
    }

    static func defaultOutput() -> AudioObjectID? {
        let device: AudioObjectID? = get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
                                         scope: kAudioObjectPropertyScopeGlobal, element: kAudioObjectPropertyElementMain)
        return device == 0 ? nil : device
    }

    static func volume(_ device: AudioObjectID) -> Double? {
        let out = kAudioDevicePropertyScopeOutput
        if let main: Float32 = get(device, kAudioDevicePropertyVolumeScalar, scope: out, element: kAudioObjectPropertyElementMain) {
            return Double(main) * 100
        }
        let channels = [AudioObjectPropertyElement(1), 2].compactMap { (element: AudioObjectPropertyElement) -> Float32? in
            get(device, kAudioDevicePropertyVolumeScalar, scope: out, element: element)
        }
        guard !channels.isEmpty else { return nil }
        return Double(channels.reduce(0, +) / Float32(channels.count)) * 100
    }

    static func mute(_ device: AudioObjectID) -> Bool? {
        let value: UInt32? = get(device, kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput, element: kAudioObjectPropertyElementMain)
        return value.map { $0 != 0 }
    }

    static func uid(_ device: AudioObjectID) -> String? {
        string(device, kAudioDevicePropertyDeviceUID)
    }

    static func allDevices() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var devices = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return [] }
        return devices
    }

    static func outputDevices() -> [AudioOutput] {
        allDevices().compactMap { device in
            var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput,
                                                     mElement: kAudioObjectPropertyElementMain)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0,
                  let id = uid(device), let name = string(device, kAudioObjectPropertyName) else { return nil }
            let transport: UInt32 = get(device, kAudioDevicePropertyTransportType, scope: kAudioObjectPropertyScopeGlobal,
                                        element: kAudioObjectPropertyElementMain) ?? 0
            let source: UInt32? = get(device, kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput,
                                      element: kAudioObjectPropertyElementMain)
            let (kind, detail) = AudioOutput.describe(transport: transport, dataSource: source)
            let hasVolume = !volumeElements(device).isEmpty
            return AudioOutput(id: id, name: name, kind: kind, detail: detail, hasVolume: hasVolume,
                               volume: hasVolume ? volume(device) : nil)
        }
    }

    private static func get<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                               scope: AudioObjectPropertyScope, element: AudioObjectPropertyElement) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var size = UInt32(MemoryLayout<T>.size)
        let pointer = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<T>.size, alignment: MemoryLayout<T>.alignment)
        defer { pointer.deallocate() }
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, pointer) == noErr else { return nil }
        return pointer.load(as: T.self)
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func settable(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
        guard AudioObjectHasProperty(device, &address) else { return false }
        var isSettable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &isSettable) == noErr && isSettable.boolValue
    }

    private static func set<T>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement, _ value: T) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
        var copy = value
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<T>.size), &copy) == noErr
    }

    // MARK: - Media keys (Accessibility)

    public var accessibilityTrusted: Bool { AXIsProcessTrusted() }

    public func requestAccessibility() {
        let first = lock.withLock { () -> Bool in
            defer { accessibilityAsked = true }
            return !accessibilityAsked
        }
        guard first else { return }
        Log.controls.notice("Asking macOS for the Accessibility permission (media keys)")
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    public func press(_ key: MediaKey) throws(ControlError) {
        guard AXIsProcessTrusted() else {
            Log.controls.notice("Media key not sent: Accessibility permission missing")
            throw .osPermissionRequired("Accessibility")
        }
        // NX_KEYTYPE_PLAY 16, NX_KEYTYPE_NEXT 17, NX_KEYTYPE_PREVIOUS 18 (ev_keymap.h).
        let code: Int = switch key {
        case .playPause: 16
        case .next: 17
        case .previous: 18
        }
        for down in [true, false] {
            let state = down ? 0xA : 0xB
            guard let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                                 modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                                 timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                                                 data1: (code << 16) | (state << 8), data2: -1) else {
                Log.controls.error("Couldn't create the media key event for \(key.rawValue, privacy: .public)")
                throw .failed("The media key couldn't be sent.")
            }
            event.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    // MARK: - Applications

    public func appName(bundleID: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    public func launch(bundleID: String) async throws(ControlError) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { throw .notFound("That app isn't installed.") }
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        } catch {
            Log.controls.error("Opening \(bundleID) failed: \(String(describing: error), privacy: .public)")
            throw .failed("The app couldn't be opened.")
        }
    }

    public func runningApps() -> [RunningApp] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier else { return nil }
            return RunningApp(bundleID: id, name: app.localizedName ?? id)
        }
    }

    public func appIcon(bundleID: String) -> Data? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        let side = 96
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }

    public func quit(bundleID: String, force: Bool) throws(ControlError) {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard !apps.isEmpty else { throw .notFound("That app isn't running.") }
        for app in apps {
            let asked = force ? app.forceTerminate() : app.terminate()
            if !asked { Log.controls.error("\(force ? "Force quit" : "Quit", privacy: .public) of \(bundleID) (pid \(app.processIdentifier, privacy: .public)) was refused") }
        }
    }

    // MARK: - Per-app media (Automation)

    public func isInstalled(bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    public func mediaAppCommand(bundleID: String, command: MediaKey) async throws(ControlError) {
        // Fixed scripts only (docs 6.7): the bundle ID is checked against
        // ControlsHandler.mediaApps before this is called.
        let verb = switch command {
        case .playPause: "playpause"
        case .next: "next track"
        case .previous: "previous track"
        }
        let source = "tell application id \"\(bundleID)\" to \(verb)"
        let result: (ok: Bool, code: Int) = await MainActor.run {
            var error: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&error)
            return (error == nil, (error?[NSAppleScript.errorNumber] as? Int) ?? 0)
        }
        if result.ok { return }
        if result.code == -1743 {
            Log.controls.notice("\(command.rawValue, privacy: .public) to \(bundleID, privacy: .public) refused: Automation permission missing")
            throw .osPermissionRequired("Automation")
        }
        Log.controls.error("\(command.rawValue, privacy: .public) to \(bundleID, privacy: .public) failed: AppleScript error \(result.code, privacy: .public)")
        throw .failed("The app didn't respond (\(result.code)).")
    }

    /// Apps whose song can be read, in the order they're asked.
    static let nowPlayingApps = ["com.apple.Music", "com.spotify.client"]
    private var automationRefused: Set<String> = []

    /// The system Now Playing when it can be read (it covers Music and
    /// Spotify too); otherwise Music and Spotify through AppleScript.
    public func nowPlaying() async -> NowPlaying? {
        if let systemNowPlaying {
            let reading = await systemNowPlaying.read()
            let works = reading.failure == nil
            let changed = lock.withLock { () -> Bool in
                defer { systemNowPlayingWorks = works }
                return systemNowPlayingWorks != works
            }
            if changed {
                if let failure = reading.failure {
                    Log.controls.error("System Now Playing unavailable (\(failure, privacy: .public)); reading Music and Spotify instead")
                } else {
                    Log.controls.notice("System Now Playing is being read")
                }
            }
            if works { return reading.song }
        }
        return await appleScriptNowPlaying()
    }

    public func nowPlayingArtwork() async -> NowPlayingArtwork? {
        guard let systemNowPlaying, lock.withLock({ systemNowPlayingWorks }) != false else { return nil }
        return await systemNowPlaying.artwork()
    }

    public func isRunning(bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Music, then Spotify: a playing song first, else a paused one.
    private func appleScriptNowPlaying() async -> NowPlaying? {
        var paused: NowPlaying?
        for bundleID in Self.nowPlayingApps {
            // Only apps already running: asking launches the app otherwise.
            guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else { continue }
            // Never show the Automation prompt for a background poll: only
            // read when the Mac user already allowed it (media actions ask).
            guard Self.mayAutomate(bundleID) else {
                if lock.withLock({ automationRefused.insert(bundleID).inserted }) {
                    Log.controls.notice("Now playing: not reading \(bundleID, privacy: .public): Automation permission not given yet (logged once)")
                }
                continue
            }
            lock.withLock { _ = automationRefused.remove(bundleID) }
            // A 2 s limit: a player that is quitting or busy would otherwise
            // hold the main thread for AppleScript's 2-minute default.
            let source = """
            with timeout of 2 seconds
                tell application id "\(bundleID)"
                    if player state is stopped then return ""
                    return (player state as text) & linefeed & (name of current track) & linefeed & (artist of current track)
                end tell
            end timeout
            """
            let text: String? = await MainActor.run {
                var error: NSDictionary?
                let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
                if let error {
                    Log.controls.debug("Now playing from \(bundleID, privacy: .public) unavailable: AppleScript error \((error[NSAppleScript.errorNumber] as? Int) ?? 0, privacy: .public)")
                    return nil
                }
                return result?.stringValue
            }
            guard let text, !text.isEmpty else { continue }
            let parts = text.components(separatedBy: "\n")
            guard parts.count >= 3 else { continue }
            let playing = NowPlaying(title: String(parts[1].prefix(120)), artist: String(parts[2].prefix(120)), app: bundleID,
                                     playing: parts[0] == "playing")
            if playing.playing { return playing }
            if paused == nil { paused = playing }
        }
        return paused
    }

    /// Whether Automation of `bundleID` is already allowed (never prompts).
    static func mayAutomate(_ bundleID: String) -> Bool {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return false }
        return AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, false) == noErr
    }

    // MARK: - Shortcuts

    public func shortcutNames() async -> [String] {
        let output: String
        do {
            output = try await Self.runTool(["list"], timeout: 15)
        } catch {
            Log.controls.error("Listing Shortcuts failed: \(String(describing: error), privacy: .public)")
            output = ""
        }
        return output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    public func runShortcut(_ name: String) async throws(ControlError) {
        do {
            _ = try await Self.runTool(["run", name], timeout: 120)
        } catch {
            Log.controls.error("Shortcut \(name) didn't finish: \(String(describing: error), privacy: .public)")
            throw .failed("The Shortcut didn't finish.")
        }
    }

    /// `/usr/bin/shortcuts` with a fixed argument list (docs 6.7).
    static func runTool(_ arguments: [String], timeout: TimeInterval) async throws -> String {
        try await ToolRunner.run("/usr/bin/shortcuts", arguments, timeout: timeout, outputLimit: 262_144).text
    }
}
