import Foundation

/// What the Mac user allows (docs 6.7): which apps devices may launch and
/// which Shortcuts they may run. Quitting is limited to running Dock apps.
/// Kept by the Mac app in a signed `controls.json`.
public struct ControlSettings: Codable, Sendable, Equatable {
    public var launchableApps: [String]      // bundle IDs
    public var shortcuts: [String]           // names

    public init(launchableApps: [String] = [], shortcuts: [String] = []) {
        self.launchableApps = launchableApps
        self.shortcuts = shortcuts
    }

    /// Apps never quit from a companion: the system would misbehave.
    public static let neverQuit: Set<String> = ["com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver"]

    /// Reverse-DNS bundle identifiers only.
    public static func isBundleID(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return text.count <= 155 && parts.count >= 2 && parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        }
    }
}
