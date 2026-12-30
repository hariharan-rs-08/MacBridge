import Foundation

/// Connects Claude Code's status line to MacBridge (Claude widget,
/// 2026-12-26; docs: code.claude.com/docs/en/statusline).
///
/// After each reply Claude Code runs the configured status-line command and
/// hands it a JSON object on standard input: the model, the session's cost
/// estimate and context use, and, on Pro, Max and Ultra plans, how much of
/// the 5-hour and weekly usage limits is used (`rate_limits`). MacBridge's
/// command keeps the newest object of each session in `sessions/`, where
/// `ClaudeUsageState` reads it. Nothing is sent anywhere else.
///
/// Connecting changes `~/.claude/settings.json` (only `statusLine`; a copy
/// of the file is kept first). A status line the user already had keeps
/// working: MacBridge's command runs it with the same input and shows its
/// output. Disconnecting puts it back.
public struct ClaudeCodeLink: Sendable {
    public enum Status: Equatable, Sendable {
        /// MacBridge's command is the status line.
        case connected
        case notConnected
        /// The settings file couldn't be read (not JSON): left alone.
        case unreadableSettings
    }

    public enum LinkError: Error, LocalizedError {
        case unreadableSettings(String)
        public var errorDescription: String? {
            switch self {
            case let .unreadableSettings(path):
                "Claude Code's settings file (\(path)) isn't valid JSON, so MacBridge left it unchanged."
            }
        }
    }

    /// MacBridge's folder for Claude Code (the script and the sessions).
    public let folder: URL
    /// Claude Code's user settings.
    public let settingsFile: URL

    public init(folder: URL = ClaudeCodeLink.defaultFolder, settingsFile: URL = ClaudeCodeLink.defaultSettingsFile) {
        self.folder = folder
        self.settingsFile = settingsFile
    }

    public static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacBridge", isDirectory: true)
            .appendingPathComponent("ClaudeCode", isDirectory: true)
    }

    public static var defaultSettingsFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude", isDirectory: true)
            .appendingPathComponent("settings.json")
    }

    var sessionsFolder: URL { folder.appendingPathComponent("sessions", isDirectory: true) }
    var scriptFile: URL { folder.appendingPathComponent("statusline.sh") }
    /// The user's own status line (JSON), to put back when disconnecting.
    var previousStatusLineFile: URL { folder.appendingPathComponent("previous-statusline.json") }
    /// Its command alone, which the script runs.
    var previousCommandFile: URL { folder.appendingPathComponent("previous-command") }
    var backupFile: URL { folder.appendingPathComponent("settings-backup.json") }

    /// The command in Claude Code's settings: the script's path, quoted for the shell.
    var command: String { "'" + scriptFile.path.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Saves the input as `sessions/<session_id>.json` (atomically, only while
    /// the folder exists, so nothing piles up after disconnecting), then runs
    /// the user's previous status line, if any, with the same input.
    static let script = """
    #!/bin/sh
    # MacBridge: keeps Claude Code's status line data for the Claude widget.
    # Written by MacBridge; removed when you disconnect in MacBridge Settings.
    dir=$(dirname "$0")
    input=$(cat)
    id=$(printf '%s\\n' "$input" | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\\([A-Za-z0-9_-]\\{1,80\\}\\)".*/\\1/p' | head -n 1)
    if [ -n "$id" ] && [ -d "$dir/sessions" ]; then
      tmp="$dir/sessions/.$id.$$"
      printf '%s\\n' "$input" > "$tmp" && mv -f "$tmp" "$dir/sessions/$id.json"
    fi
    if [ -f "$dir/previous-command" ]; then
      printf '%s\\n' "$input" | /bin/sh -c "$(cat "$dir/previous-command")"
    fi
    exit 0

    """

    /// Whether Claude Code is on this Mac: its command in a usual place, or
    /// its `~/.claude` folder (made on first run, whatever installed it).
    public var isInstalled: Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let files = FileManager.default
        let commands = ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude",
                        "/usr/local/bin/claude", "\(home)/.npm-global/bin/claude", "\(home)/.bun/bin/claude"]
        if commands.contains(where: { files.isExecutableFile(atPath: $0) }) { return true }
        var folder: ObjCBool = false
        return files.fileExists(atPath: settingsFile.deletingLastPathComponent().path, isDirectory: &folder) && folder.boolValue
    }

    public var status: Status {
        guard let settings = try? readSettings() else { return .unreadableSettings }
        return isOurs(settings["statusLine"]) ? .connected : .notConnected
    }

    /// Installs the script and makes it Claude Code's status line.
    public func connect() throws {
        let files = FileManager.default
        var settings = try readSettings()
        try files.createDirectory(at: sessionsFolder, withIntermediateDirectories: true)
        try Data(Self.script.utf8).write(to: scriptFile, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptFile.path)
        if files.fileExists(atPath: settingsFile.path), !files.fileExists(atPath: backupFile.path) {
            try files.copyItem(at: settingsFile, to: backupFile)
        }
        var line: [String: Any] = [:]
        if let existing = settings["statusLine"] as? [String: Any], !isOurs(existing) {
            // Keep the user's status line running behind ours.
            try JSONSerialization.data(withJSONObject: existing).write(to: previousStatusLineFile, options: .atomic)
            if let previous = existing["command"] as? String, !previous.isEmpty {
                try Data(previous.utf8).write(to: previousCommandFile, options: .atomic)
            }
            line = existing
        } else if let existing = settings["statusLine"] as? [String: Any] {
            line = existing
        }
        line["type"] = "command"
        line["command"] = command
        settings["statusLine"] = line
        try writeSettings(settings)
        Log.claude.notice("Claude Code connected: MacBridge's status line is set (the previous one \(files.fileExists(atPath: self.previousCommandFile.path) ? "runs behind it" : "didn't exist", privacy: .public))")
    }

    /// Puts the previous status line back (or none) and deletes MacBridge's files.
    public func disconnect() throws {
        let files = FileManager.default
        var settings = try readSettings()
        if isOurs(settings["statusLine"]) {
            if let data = try? Data(contentsOf: previousStatusLineFile),
               let previous = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                settings["statusLine"] = previous
            } else {
                settings["statusLine"] = nil
            }
            try writeSettings(settings)
        }
        for file in [sessionsFolder, scriptFile, previousStatusLineFile, previousCommandFile] {
            try? files.removeItem(at: file)
        }
        Log.claude.notice("Claude Code disconnected: status line restored, session data deleted")
    }

    func isOurs(_ statusLine: Any?) -> Bool {
        guard let line = statusLine as? [String: Any], let command = line["command"] as? String else { return false }
        return command.contains("MacBridge/ClaudeCode/statusline.sh") || command == self.command
    }

    /// The settings as a JSON object; empty when the file doesn't exist.
    func readSettings() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: settingsFile.path) else { return [:] }
        let data = try Data(contentsOf: settingsFile)
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LinkError.unreadableSettings(settingsFile.path)
        }
        return object
    }

    func writeSettings(_ settings: [String: Any]) throws {
        try FileManager.default.createDirectory(at: settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try (data + Data("\n".utf8)).write(to: settingsFile, options: .atomic)
    }
}
