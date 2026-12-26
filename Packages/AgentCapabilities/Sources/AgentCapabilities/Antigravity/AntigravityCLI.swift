import Foundation

/// Google Antigravity's quota, as `agy usage --json` reports it
/// (antigravity.google/docs/cli/commands/usage): model groups (Gemini;
/// Claude and GPT), each with a 5-hour and a weekly bucket on Pro and
/// Ultra plans, or a weekly one on Free and AI Plus.
public struct AntigravityUsage: Sendable, Equatable {
    public struct Bucket: Sendable, Equatable {
        public enum Window: Sendable, Equatable { case fiveHour, weekly, other(String) }
        public var id: String
        public var window: Window
        /// 0…1 of the bucket left (`remaining_fraction`); nil when the
        /// bucket counts in units instead (`remaining_amount`).
        public var remaining: Double?
        public var remainingAmount: Double?
        /// Nil for a pool not used yet (agy reports 1970-01-01).
        public var resets: Date?
    }

    public struct Group: Sendable, Equatable {
        public var name: String
        public var buckets: [Bucket]
    }

    public var groups: [Group]

    /// Reads agy's output: the CLI envelope `{"status":"SUCCESS","command":
    /// {"data":{"groups":…}}}`, or a bare `{"groups":…}`. Lines agy prints
    /// around the JSON are skipped. Disabled buckets are left out.
    public static func parse(_ text: String) -> AntigravityUsage? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [String: Any] else { return nil }
        if let status = object["status"] as? String, status.uppercased() != "SUCCESS" { return nil }
        let data = ((object["command"] as? [String: Any])?["data"] as? [String: Any])
            ?? (object["response"] as? [String: Any]) ?? object
        guard let groups = data["groups"] as? [[String: Any]] else { return nil }
        return AntigravityUsage(groups: groups.compactMap(group))
    }

    static func group(_ raw: [String: Any]) -> Group? {
        let buckets = (raw["buckets"] as? [[String: Any]] ?? []).compactMap(bucket)
        guard !buckets.isEmpty else { return nil }
        return Group(name: (raw["name"] as? String) ?? (raw["displayName"] as? String) ?? "Models", buckets: buckets)
    }

    static func bucket(_ raw: [String: Any]) -> Bucket? {
        if raw["disabled"] as? Bool == true { return nil }
        let id = (raw["id"] ?? raw["bucketId"] ?? raw["bucket_id"]) as? String ?? ""
        let windowText = ((raw["window"] as? String) ?? id).lowercased()
        let window: Bucket.Window = windowText.contains("5h") || windowText.contains("five") || windowText.contains("hour") ? .fiveHour
            : windowText.contains("week") ? .weekly : .other(windowText)
        let remaining = number(raw["remaining_fraction"] ?? raw["remainingFraction"]).map { min(1, max(0, $0)) }
        let amount = number(raw["remaining_amount"] ?? raw["remainingAmount"])
        guard remaining != nil || amount != nil else { return nil }
        let resets = ((raw["reset_time"] ?? raw["resetTime"]) as? String).flatMap(date)
        return Bucket(id: id, window: window, remaining: remaining, remainingAmount: amount,
                      resets: resets.flatMap { $0.timeIntervalSince1970 > 86_400 ? $0 : nil })
    }

    static func number(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber: number.doubleValue
        case let text as String: Double(text)
        default: nil
        }
    }

    static func date(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}

/// Why the quota couldn't be read.
public enum AntigravityProblem: Error, Sendable, Equatable {
    /// No `agy` in the usual places.
    case notInstalled
    /// `agy` is there but not signed in (or signed in with a Gemini API key,
    /// which has no account quota).
    case signedOut
    case failed(String)
}

/// Runs Google's Antigravity CLI (`agy`) for the Antigravity widget
/// (2026-12-26). MacBridge doesn't ship `agy`: Settings › Antigravity runs
/// Google's installer and `agy login` in Terminal, where the person sees
/// them; afterwards `agy usage --json` runs in the background, with no
/// shell, a fixed argument list and a timeout (docs 6.7). agy keeps its own
/// sign-in in the Keychain; MacBridge never reads it.
public struct AntigravityCLI: Sendable {
    /// Google's installer: `~/.local/bin/agy`. The macOS script takes only
    /// `--dir` (`--skip-path` is Windows-only and stops it), and its last
    /// step (`agy install`) may add `~/.local/bin` to the shell's PATH.
    /// MacBridge doesn't need that: it runs agy by its full path.
    public static let installCommand = "curl -fsSL https://antigravity.google/cli/install.sh | bash"

    /// MacBridge's folder for Antigravity (working folder and Terminal scripts).
    public let folder: URL
    private let candidates: [String]

    public init(folder: URL = AntigravityCLI.defaultFolder, candidates: [String]? = nil) {
        self.folder = folder
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        self.candidates = candidates ?? ["\(home)/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
    }

    public static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacBridge", isDirectory: true)
            .appendingPathComponent("Antigravity", isDirectory: true)
    }

    /// Where `agy` is, if installed.
    public var executable: String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private var environment: [String: String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["PATH": "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"]
    }

    private var workFolder: URL {
        let work = folder.appendingPathComponent("work", isDirectory: true)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        return work
    }

    /// `agy usage --json`.
    public func usage() async -> Result<AntigravityUsage, AntigravityProblem> {
        guard let agy = executable else { return .failure(.notInstalled) }
        do {
            let output = try await ToolRunner.run(agy, ["usage", "--json"], environment: environment, directory: workFolder, timeout: 25)
            guard let usage = AntigravityUsage.parse(output.text) else {
                Log.antigravity.error("agy usage --json printed no quota (\(output.text.utf8.count, privacy: .public) bytes)")
                return await signedIn(agy) ? .failure(.failed(String(localized: "Antigravity didn’t report a quota."))) : .failure(.signedOut)
            }
            Log.antigravity.info("Antigravity quota read: \(usage.groups.count, privacy: .public) model groups")
            return .success(usage)
        } catch .timedOut {
            return .failure(.failed(String(localized: "Antigravity didn’t answer in time.")))
        } catch .couldNotStart {
            return .failure(.notInstalled)
        } catch {
            return await signedIn(agy) ? .failure(.failed(String(localized: "Antigravity couldn’t read the quota."))) : .failure(.signedOut)
        }
    }

    /// `agy login --status` exits 0 when signed in.
    func signedIn(_ agy: String) async -> Bool {
        (try? await ToolRunner.run(agy, ["login", "--status"], environment: environment, directory: workFolder, timeout: 15)) != nil
    }

    public enum TerminalTask: Sendable { case install, signIn }

    /// A `.command` file that Terminal runs when opened (no Automation
    /// permission needed): Google's installer, or `agy login`.
    public func terminalScript(_ task: TerminalTask) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let quotedAgy = "'" + (executable ?? "\(FileManager.default.homeDirectoryForCurrentUser.path)/.local/bin/agy")
            .replacingOccurrences(of: "'", with: "'\\''") + "'"
        let (name, body) = switch task {
        case .install: ("install-antigravity-cli.command", """
            echo "Installing the Antigravity CLI with Google's installer (antigravity.google/cli/install.sh)…"
            echo "It goes to ~/.local/bin/agy. Google's installer may add that folder to your shell's PATH."
            echo
            \(Self.installCommand)
            """)
        case .signIn: ("sign-in-to-antigravity.command", """
            echo "Signing in to Antigravity. Your browser opens; MacBridge never sees your account or sign-in."
            echo
            \(quotedAgy) login
            """)
        }
        let script = """
        #!/bin/sh
        # Written by MacBridge (Settings › Antigravity).
        \(body)
        echo
        echo "Done. You can close this window and go back to MacBridge."

        """
        let url = folder.appendingPathComponent(name)
        try Data(script.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }
}
