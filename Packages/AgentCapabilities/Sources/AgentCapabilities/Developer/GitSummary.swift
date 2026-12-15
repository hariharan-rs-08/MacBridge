import Foundation

/// A repository at a glance (FR-08), read with the hardened invocation of
/// docs 6.7 (R-31).
public struct RepoSummary: Sendable, Equatable {
    public var name: String
    public var branch: String
    public var ahead: Int
    public var behind: Int
    public var changes: Int
    public var lastCommit: String

    public init(name: String, branch: String, ahead: Int, behind: Int, changes: Int, lastCommit: String) {
        self.name = name
        self.branch = branch
        self.ahead = ahead
        self.behind = behind
        self.changes = changes
        self.lastCommit = lastCommit
    }
}

public enum GitSummary {
    public static let git = "/usr/bin/git"

    /// Flags that stop a repository's own config from running programs.
    static func hardened(_ repo: URL) -> [String] {
        ["-C", repo.path, "--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null",
         "-c", "core.untrackedCache=false", "-c", "protocol.allow=never"]
    }

    static let environment = ["GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0",
                              "GIT_OPTIONAL_LOCKS": "0"]

    public enum Problem: Error, Sendable, Equatable {
        case notARepository
        /// The repository's own config names programs git could run during
        /// `status` (clean/smudge filters, fsmonitor, includes): not read.
        case unsafeConfig(String)
        case failed
    }

    /// Config keys that make `git status` run a program, or pull in more config.
    static func risky(_ key: String) -> Bool {
        let key = key.lowercased()
        if key.hasPrefix("filter.") && (key.hasSuffix(".clean") || key.hasSuffix(".smudge") || key.hasSuffix(".process")) { return true }
        if key.hasPrefix("include.") || key.hasPrefix("includeif.") { return true }
        return ["core.fsmonitor", "core.hookspath", "core.sshcommand", "core.gitproxy"].contains(key)
    }

    public static func summary(of repo: URL, timeout: TimeInterval = 5) async throws(Problem) -> RepoSummary {
        // Read the repository's own config first (reading runs nothing).
        let config: ToolRunner.Output
        do {
            config = try await ToolRunner.run(git, hardened(repo) + ["config", "--local", "--list", "--name-only"],
                                              environment: environment, timeout: timeout, outputLimit: 65_536)
        } catch {
            Log.developer.debug("git config failed for \(repo.path) (\(String(describing: error), privacy: .public)): not a repository")
            throw .notARepository
        }
        if let key = config.text.split(separator: "\n").map(String.init).first(where: risky) {
            Log.developer.debug("Repository \(repo.path) not read: its config sets \(key, privacy: .public), which could run programs")
            throw .unsafeConfig(key)
        }

        let status: ToolRunner.Output
        do {
            status = try await ToolRunner.run(git, hardened(repo) + ["status", "--porcelain=v2", "--branch", "--no-renames"],
                                              environment: environment, timeout: timeout)
        } catch {
            Log.developer.debug("git status failed for \(repo.path): \(String(describing: error), privacy: .public)")
            throw .failed
        }
        var summary = parse(status: status.text)
        summary.name = repo.lastPathComponent
        if let log = try? await ToolRunner.run(git, hardened(repo) + ["log", "-1", "--format=%s", "--no-show-signature"],
                                               environment: environment, timeout: timeout, outputLimit: 4096) {
            summary.lastCommit = String(log.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        }
        return summary
    }

    static func parse(status: String) -> RepoSummary {
        var summary = RepoSummary(name: "", branch: "?", ahead: 0, behind: 0, changes: 0, lastCommit: "")
        for line in status.split(separator: "\n") {
            if line.hasPrefix("# branch.head ") {
                summary.branch = String(line.dropFirst("# branch.head ".count))
            } else if line.hasPrefix("# branch.ab ") {
                for part in line.dropFirst("# branch.ab ".count).split(separator: " ") {
                    if part.hasPrefix("+") { summary.ahead = Int(part.dropFirst()) ?? 0 }
                    if part.hasPrefix("-") { summary.behind = Int(part.dropFirst()) ?? 0 }
                }
            } else if !line.hasPrefix("#") {
                summary.changes += 1
            }
        }
        return summary
    }
}
