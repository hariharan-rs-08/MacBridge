import BridgeCore
import BridgeProtocol
import Foundation
import OSLog

/// The companion's diagnostics file (roadmap Phase 1; docs 6.12):
/// versions, the connection history, widget status and the app's own log,
/// redacted. No keys, codes or full addresses.
public enum CompanionDiagnostics {
    @MainActor
    public static func report(_ controller: CompanionController, systemVersion: String, model: String, now: Date = Date()) async -> String {
        var lines: [String] = []
        lines.append("MacBridge for iPhone and iPad \(controller.dependencies.appVersion) — diagnostics, \(now.formatted(.iso8601))")
        lines.append("\(systemVersion), \(model); protocol \(ProtocolVersion.supported), renderer level \(ProtocolVersion.rendererLevel)")
        lines.append("Device key: \(controller.keyStorage?.rawValue ?? "not created")")
        lines.append("Local Network denied: \(controller.localNetworkDenied)")
        lines.append("")
        lines.append("Screen: \(controller.screen)")
        if let mac = controller.mac {
            lines.append("Paired Mac: agent \(mac.agentID), pin \(mac.agentPin.rawValue), \(mac.hosts.count) addresses, port \(mac.port)")
        }
        if let welcome = controller.welcome {
            lines.append("Mac app \(welcome.agentVersion), protocol \(welcome.protocolVersion), \(welcome.capabilities.count) capabilities")
        }
        lines.append("Nearby on Bonjour: \(controller.nearby.count)")
        lines.append("Widgets: \(controller.widgets.widgets.count)\(controller.widgets.problem.map { " (\($0))" } ?? "")")
        for widget in controller.widgets.widgets {
            lines.append("  \(widget.id): \(Self.describe(widget.status))\(widget.warnings.isEmpty ? "" : ", \(widget.warnings.count) warnings")")
        }
        lines.append("")
        lines.append("Connection history:")
        lines += controller.history.suffix(100)
        lines.append("")
        lines.append("Log (last hour):")
        lines += Self.recentLog(since: now.addingTimeInterval(-3600))
        return Redactor.redact(lines.joined(separator: "\n"))
    }

    static func describe(_ status: WidgetStatus) -> String {
        switch status {
        case .ready: "ready"
        case .fallback: "fallback"
        case let .needsUpdate(level): "needs renderer level \(level)"
        case let .rejected(reason): "rejected: \(reason)"
        }
    }

    static func recentLog(since date: Date, limit: Int = 500) -> [String] {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier),
              let entries = try? store.getEntries(at: store.position(date: date),
                                                  matching: NSPredicate(format: "subsystem BEGINSWITH %@", "com.macbridge"))
        else {
            Log.controller.error("Diagnostics: the unified log couldn't be read")
            return ["(log unavailable)"]
        }
        let lines = entries.compactMap { $0 as? OSLogEntryLog }.suffix(limit).map {
            "\($0.date.formatted(.iso8601)) [\($0.category)] \($0.composedMessage)"
        }
        return lines.isEmpty ? ["(no entries)"] : Array(lines)
    }
}
