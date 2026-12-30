import BridgeProtocol
import Foundation
import Testing
@testable import AgentCapabilities

@Suite("Antigravity widget")
struct AntigravityTests {
    /// `agy usage --json` as agy 1.5.22 printed it (ClaudeBar's fixture),
    /// with a log line before it and Go's epoch-zero time on unused pools.
    static let output = #"""
    Checking for updates…
    {"conversation_id":"","status":"SUCCESS","response":"Gemini Models\tWeekly Limit Remaining\t86%\t2026-12-08T06:13:58Z\n","duration_seconds":0,"num_turns":0,"command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.85,"reset_time":"2026-12-08T06:13:58Z"},{"id":"gemini-5h","window":"5h","remaining_fraction":0.08,"reset_time":"2026-12-01T11:13:58Z"}]},{"name":"Claude and GPT models","buckets":[{"id":"3p-weekly","window":"weekly","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"},{"id":"3p-5h","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"},{"id":"3p-old","window":"daily","remaining_fraction":1,"disabled":true}]}]}}}
    """#

    @Test func parsesTheCLIEnvelope() throws {
        let usage = try #require(AntigravityUsage.parse(Self.output))
        #expect(usage.groups.map(\.name) == ["Gemini Models", "Claude and GPT models"])
        #expect(usage.groups[0].buckets.first { $0.window == .fiveHour }?.remaining == 0.08)
        #expect(usage.groups[1].buckets.count == 2, "disabled bucket left out")
        #expect(usage.groups[1].buckets.allSatisfy { $0.resets == nil }, "epoch zero means unused")
    }

    @Test func refusesFailuresAndNoise() {
        #expect(AntigravityUsage.parse(#"{"status":"ERROR","response":"not signed in"}"#) == nil)
        #expect(AntigravityUsage.parse("agy: command not found") == nil)
    }

    @Test func showsTheMostUsedGroupAsPercentUsed() throws {
        let usage = try #require(AntigravityUsage.parse(Self.output))
        let now = ISO8601DateFormatter().date(from: "2026-12-01T09:00:00Z")!
        let items = AntigravityUsageState.items(last: (.success(usage), now), lastSuccess: (usage, now), reading: false, now: now)
        #expect(items["antigravity.group"] == .text("Gemini models"))
        #expect(items["antigravity.fiveHour"] == .number(92))
        #expect(items["antigravity.fiveHourBand"] == .text("warning"))
        #expect(items["antigravity.weekly"] == .number(15))
        #expect(items["antigravity.weeklyBand"] == .text("calm"))
        #expect(items["antigravity.hasFiveHour"] == .bool(true))
        // The large card's groups, in agy's order.
        #expect(items["antigravity.g1.name"] == .text("Gemini models"))
        #expect(items["antigravity.g2.name"] == .text("Claude and GPT models"))
        #expect(items["antigravity.g2.fiveHourReset"] == .text("Starts when you use it"))
    }

    @Test func aBucketPastItsResetIsUnused() throws {
        let usage = try #require(AntigravityUsage.parse(Self.output))
        let later = ISO8601DateFormatter().date(from: "2026-12-01T12:00:00Z")!
        let items = AntigravityUsageState.items(last: (.success(usage), later), lastSuccess: (usage, later), reading: false, now: later)
        #expect(items["antigravity.fiveHour"] == .number(0))
        #expect(items["antigravity.group"] == .text("Gemini models"), "weekly 15% used is still the most")
    }

    @Test func statesBeforeAndAfterProblems() throws {
        let now = Date()
        #expect(AntigravityUsageState.items(last: nil, lastSuccess: nil, reading: true, now: now)["antigravity.status"] == .text("loading"))
        #expect(AntigravityUsageState.items(last: (.failure(.notInstalled), now), lastSuccess: nil, reading: false, now: now)["antigravity.status"] == .text("off"))
        #expect(AntigravityUsageState.items(last: (.failure(.signedOut), now), lastSuccess: nil, reading: false, now: now)["antigravity.status"] == .text("signedOut"))
        // A passing failure keeps the last quota on screen.
        let usage = try #require(AntigravityUsage.parse(Self.output))
        let items = AntigravityUsageState.items(last: (.failure(.failed("timeout")), now), lastSuccess: (usage, now), reading: false, now: now)
        #expect(items["antigravity.status"] == .text("ready"))
    }

    @Test func widgetValidatesAndFallsBackBeforeLevel9() throws {
        let data = try JSONEncoder().encode(WidgetCatalog(catalogVersion: 1, widgets: AntigravityWidgets.all))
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
