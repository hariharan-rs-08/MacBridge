import AgentRuntime
import AgentStore
import Foundation

/// The audit log on disk (FR-14): `Audit/audit.jsonl`, rotated at 5 MB,
/// entries kept 30 days, viewable in the Mac app.
public final class FileAuditSink: AuditReading, @unchecked Sendable {
    public let log: JSONLinesLog<AuditEntry>

    public init(folder: URL) {
        log = JSONLinesLog(folder: folder.appendingPathComponent("Audit"), name: "audit") { $0.time }
    }

    public func record(_ entry: AuditEntry) async { log.append(entry) }

    public func recent() async -> [AuditEntry] { entries() }

    public func entries(limit: Int = 1000) -> [AuditEntry] { log.entries(limit: limit) }
}
