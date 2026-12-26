import AppKit
import BridgeProtocol
import Foundation

/// The Mac's system Now Playing: what the menu bar's player shows, from any
/// app (a YouTube tab in Chrome or Dia, Podcasts, Spotify...).
///
/// Since macOS 15.4 MediaRemote only answers Apple's own processes, so
/// MacBridge runs Apple's `/usr/bin/perl` with its bundled `now-playing.pl`,
/// which loads `NowPlayingBridge.dylib` and prints one JSON line
/// (ADR-017, "System Now Playing"). Nothing from a device reaches the
/// command line. A private API: if a macOS update breaks it, this returns
/// nil and Music and Spotify are read with AppleScript as before.
public struct SystemNowPlaying: Sendable {
    public let script: URL
    public let library: URL
    static let perl = URL(fileURLWithPath: "/usr/bin/perl")
    static let timeout: Duration = .seconds(2)
    static let maxOutput = 4096
    /// The artwork line: a base64 JPEG of at most `Artwork.maxBytes`.
    static let maxArtworkOutput = 128 * 1024

    public init(script: URL, library: URL) {
        self.script = script
        self.library = library
    }

    /// The script and library inside the app bundle; nil outside the app
    /// (package tests), or when either is missing.
    public static func bundled(_ bundle: Bundle = .main) -> SystemNowPlaying? {
        guard let script = bundle.url(forResource: "now-playing", withExtension: "pl"),
              let library = bundle.url(forResource: "NowPlayingBridge", withExtension: "dylib") else { return nil }
        return SystemNowPlaying(script: script, library: library)
    }

    /// One line the bridge prints.
    struct Reading: Decodable, Equatable {
        var title: String?
        var artist: String?
        var album: String?
        var playing: Bool?
        var pid: Int32?
        var error: String?
    }

    /// The song now, or nil when nothing plays (or the reader failed: `failure` says why).
    public func read() async -> (song: NowPlaying?, failure: String?) {
        let output: Data
        do {
            output = try await run()
        } catch {
            return (nil, String(describing: error))
        }
        return Self.parse(output) { pid in NSRunningApplication(processIdentifier: pid)?.bundleIdentifier }
    }

    /// Decodes the bridge's line; `bundleID` maps the player's process to its app.
    static func parse(_ data: Data, bundleID: (Int32) -> String?) -> (song: NowPlaying?, failure: String?) {
        guard let line = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).first,
              let reading = try? JSONDecoder().decode(Reading.self, from: Data(line.utf8)) else {
            return (nil, "unreadable output (\(data.count) bytes)")
        }
        if let error = reading.error { return (nil, error) }
        let title = (reading.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return (nil, nil) }        // nothing playing
        var artist = (reading.artist ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if artist.isEmpty { artist = (reading.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let app = reading.pid.flatMap { $0 > 0 ? bundleID($0) : nil } ?? ""
        return (NowPlaying(title: String(title.prefix(120)), artist: String(artist.prefix(120)), app: app,
                           playing: reading.playing ?? false, album: String((reading.album ?? "").prefix(120))), nil)
    }

    /// The album cover now, with the song it belongs to; nil when there is
    /// none or the reader failed.
    public func artwork() async -> NowPlayingArtwork? {
        guard let output = try? await run(arguments: ["artwork"], limit: Self.maxArtworkOutput) else { return nil }
        return Self.parseArtwork(output)
    }

    struct ArtworkReading: Decodable {
        var title: String?
        var artist: String?
        var album: String?
        var jpeg: String?
    }

    /// Decodes the artwork line; only a real JPEG within the size limit is kept.
    static func parseArtwork(_ data: Data) -> NowPlayingArtwork? {
        guard let line = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).first,
              let reading = try? JSONDecoder().decode(ArtworkReading.self, from: Data(line.utf8)),
              let text = reading.jpeg, let jpeg = Data(base64Encoded: text),
              jpeg.count <= Artwork.maxBytes, jpeg.starts(with: [0xFF, 0xD8]) else { return nil }
        let trim = { (value: String?) in String((value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)) }
        return NowPlayingArtwork(title: trim(reading.title), artist: trim(reading.artist), album: trim(reading.album), jpeg: jpeg)
    }

    private struct RunError: Error, CustomStringConvertible {
        let description: String
    }

    /// Runs perl, waits at most `timeout`, keeps at most `limit` bytes.
    private func run(arguments: [String] = [], limit: Int = Self.maxOutput) async throws -> Data {
        let process = Process()
        process.executableURL = Self.perl
        process.arguments = [script.path, library.path] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let reader = Task.detached { () -> Data in
            var data = Data()
            let handle = pipe.fileHandleForReading
            while data.count < limit, let chunk = try? handle.read(upToCount: limit - data.count), !chunk.isEmpty {
                data.append(chunk)
            }
            return data
        }
        let watchdog = Task.detached {
            try? await Task.sleep(for: Self.timeout)
            if process.isRunning { process.terminate() }
        }
        let data = await reader.value
        process.waitUntilExit()
        watchdog.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw RunError(description: "perl ended with status \(process.terminationStatus)")
        }
        return data
    }
}
