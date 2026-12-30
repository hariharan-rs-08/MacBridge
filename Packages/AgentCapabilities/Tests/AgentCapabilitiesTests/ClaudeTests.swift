import BridgeProtocol
import Foundation
import Testing
@testable import AgentCapabilities

@Suite("Claude widget")
struct ClaudeTests {
    private func temporaryLink() throws -> ClaudeCodeLink {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("claude-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return ClaudeCodeLink(folder: root.appendingPathComponent("MacBridge/ClaudeCode", isDirectory: true),
                              settingsFile: root.appendingPathComponent(".claude/settings.json"))
    }

    @Test func connectKeepsOtherSettingsAndTheUsersStatusLine() throws {
        let link = try temporaryLink()
        try FileManager.default.createDirectory(at: link.settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"model":"opus","statusLine":{"type":"command","command":"echo mine","padding":1}}"#.utf8).write(to: link.settingsFile)
        try link.connect()
        #expect(link.status == .connected)
        let settings = try link.readSettings()
        #expect(settings["model"] as? String == "opus")
        #expect((settings["statusLine"] as? [String: Any])?["padding"] as? Int == 1)
        #expect(try String(contentsOf: link.previousCommandFile, encoding: .utf8) == "echo mine")
        #expect(FileManager.default.isExecutableFile(atPath: link.scriptFile.path))

        try link.disconnect()
        #expect(link.status == .notConnected)
        #expect((try link.readSettings()["statusLine"] as? [String: Any])?["command"] as? String == "echo mine")
        #expect(!FileManager.default.fileExists(atPath: link.sessionsFolder.path))
    }

    @Test func connectWithoutSettingsAndDisconnectRemovesTheStatusLine() throws {
        let link = try temporaryLink()
        try link.connect()
        #expect(link.status == .connected)
        try link.disconnect()
        #expect(try link.readSettings()["statusLine"] == nil)
    }

    @Test func invalidSettingsAreLeftAlone() throws {
        let link = try temporaryLink()
        try FileManager.default.createDirectory(at: link.settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: link.settingsFile)
        #expect(link.status == .unreadableSettings)
        #expect(throws: ClaudeCodeLink.LinkError.self) { try link.connect() }
        #expect(try String(contentsOf: link.settingsFile, encoding: .utf8) == "{ not json")
    }

    private func session(_ json: String, updated: Date) throws -> ClaudeSession {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return ClaudeSession(input: try decoder.decode(ClaudeSessionInput.self, from: Data(json.utf8)), updated: updated)
    }

    @Test func limitsComeFromTheNewestSessionThatReportedThem() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let older = try session(#"""
            {"session_id":"a","rate_limits":{"five_hour":{"used_percentage":10,"resets_at":1800003600},
             "seven_day":{"used_percentage":20,"resets_at":1800300000}},
             "cost":{"total_cost_usd":1.5,"total_lines_added":10,"total_lines_removed":2}}
            """#, updated: now.addingTimeInterval(-300))
        let newer = try session(#"""
            {"session_id":"b","model":{"display_name":"Opus"},"workspace":{"project_dir":"/x/MacBridge"},
             "context_window":{"used_percentage":34.4},
             "rate_limits":{"five_hour":{"used_percentage":80,"resets_at":1800003600},
             "seven_day":{"used_percentage":95,"resets_at":1800300000}},
             "cost":{"total_cost_usd":2.25,"total_lines_added":5,"total_lines_removed":1}}
            """#, updated: now.addingTimeInterval(-30))
        let items = ClaudeUsageState.items(connected: true, sessions: [older, newer], now: now)
        #expect(items["claude.status"] == .text("ready"))
        #expect(items["claude.fiveHour"] == .number(80))
        #expect(items["claude.fiveHourBand"] == .text("warning"))
        #expect(items["claude.fiveHourSpoken"] == .text("Almost out"))
        #expect(items["claude.fiveHourReset"] == .text("Resets in 1 h"))
        #expect(items["claude.weeklyBand"] == .text("warning"), "95% is almost out; red only at 100%")
        guard case let .rows(rows)? = items["claude.sessions"] else { Issue.record("no sessions"); return }
        #expect(rows.count == 2)
        #expect(rows.first?["project"] == .string("MacBridge"))
    }

    @Test func aWindowPastItsResetIsEmpty() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = try session(#"{"session_id":"a","rate_limits":{"five_hour":{"used_percentage":60,"resets_at":1799990000}}}"#,
                              updated: now.addingTimeInterval(-7200))
        let items = ClaudeUsageState.items(connected: true, sessions: [old], now: now)
        #expect(items["claude.fiveHour"] == .number(0))
        #expect(items["claude.fiveHourBand"] == .text("calm"))
        #expect(items["claude.fiveHourReset"] == .text("Starts when you use it"))
    }

    @Test func resetWording() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(UsageLimit.resetText(now.addingTimeInterval(7800), used: 34, weekly: false, now: now) == "Resets in 2 h 10 min")
        #expect(UsageLimit.resetText(now.addingTimeInterval(1500), used: 34, weekly: false, now: now) == "Resets in 25 min")
        #expect(UsageLimit.resetText(nil, used: 0, weekly: false, now: now) == "Starts when you use it")
        #expect(UsageLimit.resetText(now.addingTimeInterval(600), used: 100, weekly: false, now: now).hasPrefix("Resets "))
        #expect(UsageLimit.band(79) == "calm")
        #expect(UsageLimit.band(80) == "warning")
        #expect(UsageLimit.band(100) == "critical")
        #expect(UsageLimit.spoken(100) == "Used up")
    }

    @Test func statusWithoutLimitsOrConnection() {
        #expect(ClaudeUsageState.items(connected: true, sessions: [], now: Date())["claude.status"] == .text("waiting"))
        #expect(ClaudeUsageState.items(connected: false, sessions: [], now: Date())["claude.status"] == .text("off"))
        #expect(ClaudeUsageState.items(connected: false, installed: false, sessions: [], now: Date())["claude.status"] == .text("notInstalled"))
    }

    @Test func widgetValidatesAndFallsBackBeforeLevel9() throws {
        let data = try JSONEncoder().encode(WidgetCatalog(catalogVersion: 1, widgets: ClaudeWidgets.all))
        for level in [3, 6, 8, 9] {
            let report = CatalogLoader.load(data, rendererLevel: level)
            #expect(report.catalogError == nil)
            for widget in report.widgets {
                switch widget.status {
                case .ready: #expect(level >= 9, "level \(level) \(widget.id)")
                case .fallback: #expect(level < 9, "level \(level) \(widget.id)")
                default: Issue.record("level \(level) \(widget.id): \(widget.status)")
                }
            }
        }
    }
}
