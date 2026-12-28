import AppKit
import Foundation

/// Runs a script in a Terminal window the person sees: a `.command` file
/// Terminal runs when opened (no Automation permission needed). Antigravity's
/// install and sign-in, Running Servers' Restart.
public enum TerminalScript {
    /// Writes `<folder>/<name>` (mode 0700) with `body` after a `#!/bin/sh`
    /// line and a note saying MacBridge wrote it.
    public static func write(_ body: String, named name: String, in folder: URL, note: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = """
        #!/bin/sh
        # Written by MacBridge (\(note)).
        \(body)

        """
        let url = folder.appendingPathComponent(name)
        try Data(script.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }

    /// Opens the script in Terminal (or the app that opens `.command` files).
    @MainActor
    public static func open(_ script: URL) {
        if let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(script)
        }
    }

    /// One word for `sh`: single-quoted, with `'` written as `'\''`.
    public static func quote(_ word: String) -> String {
        "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
