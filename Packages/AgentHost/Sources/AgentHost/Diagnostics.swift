import BridgeCore
import Foundation
import OSLog

/// The Mac app's diagnostics file (roadmap Phase 1; docs 6.12): versions,
/// state and the last hour of MacBridge's own log, redacted. No device
/// names, keys, codes or full addresses.
public enum AgentDiagnostics {
    @MainActor
    public static func report(_ controller: AgentController, appVersion: String, now: Date = Date()) async -> String {
        var lines: [String] = []
        lines.append("MacBridge for Mac \(appVersion) — diagnostics, \(now.formatted(.iso8601))")
        lines.append("macOS \(ProcessInfo.processInfo.operatingSystemVersionString), \(Sysctl.model ?? "unknown model")")
        lines.append("")
        lines.append("Sharing: \(controller.sharing)")
        lines.append("Agent key: \(controller.keyStorage?.rawValue ?? "none"), pin \(controller.agentPin?.rawValue ?? "none")")
        if let network = controller.currentNetwork {
            lines.append("Network: \(network.interfaceName) \(network.interfaceType), router \(network.certain ? "read" : "unreadable"), trusted \(controller.currentTrustedNetwork != nil)")
        } else {
            lines.append("Network: none")
        }
        lines.append("Trusted networks: \(controller.trust?.networks.count ?? 0), share on every network: \(controller.trust?.shareOnEveryNetwork ?? false)")
        lines.append("Store problem: \(controller.storeProblem ?? "none"); identity renewed: \(controller.identityRenewed)")
        lines.append("Devices: \(controller.devices.count)")
        for (index, row) in controller.devices.enumerated() {
            let grants = row.record.grants.map(\.rawValue).joined(separator: ", ")
            lines.append("  device \(index + 1): \(row.record.platform) \(row.record.model), \(row.connected ? "connected" : "not connected"), grants [\(grants)]")
        }
        lines.append("")
        lines.append("Log (last hour):")
        lines += LogExport.recentEntries(since: now.addingTimeInterval(-3600))
        return Redactor.redact(lines.joined(separator: "\n"))
    }
}

/// MacBridge's own log entries from this process (subsystems com.macbridge.*).
enum LogExport {
    static func recentEntries(since date: Date, limit: Int = 500) -> [String] {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier),
              let entries = try? store.getEntries(at: store.position(date: date),
                                                  matching: NSPredicate(format: "subsystem BEGINSWITH %@", "com.macbridge"))
        else { return ["(log unavailable)"] }
        let lines = entries.compactMap { $0 as? OSLogEntryLog }.suffix(limit).map {
            "\($0.date.formatted(.iso8601)) [\($0.category)] \($0.composedMessage)"
        }
        return lines.isEmpty ? ["(no entries)"] : Array(lines)
    }
}

enum Sysctl {
    static var model: String? {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }
}
