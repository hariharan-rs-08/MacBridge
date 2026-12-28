import BridgeProtocol
import CompanionRenderer
import Foundation
import Testing
@testable import CompanionHost

@Suite("LiveWidgets: metric history")
@MainActor
struct MetricHistoryTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func snapshot(_ cpu: Double, at seconds: TimeInterval, cpuSampled: TimeInterval) -> MetricsSnapshot {
        MetricsSnapshot(capturedAt: start.addingTimeInterval(seconds), values: [
            MetricValue(id: "cpu.total", value: .percent(cpu), source: "test"),
            MetricValue(id: "memory.used", value: .bytes(1), source: "test"),
        ], sampledAt: ["cpu": start.addingTimeInterval(cpuSampled), "memory": start.addingTimeInterval(seconds)])
    }

    @Test func anotherGroupsUpdateAddsNoPoint() {
        let widgets = LiveWidgets()
        widgets.apply(snapshot(10, at: 0, cpuSampled: 0))
        widgets.apply(snapshot(10, at: 1, cpuSampled: 0))      // memory changed
        widgets.apply(snapshot(20, at: 2, cpuSampled: 2))
        #expect(widgets.sample(for: "cpu.total")?.history.map(\.value) == [10, 20])
        #expect(widgets.sample(for: "memory.used")?.history.count == 3)
    }

    @Test func fiveMinutesAreKeptAndCharted() throws {
        let widgets = LiveWidgets()
        for second in stride(from: 0, through: 600, by: 2) {
            widgets.apply(snapshot(Double(second), at: Double(second), cpuSampled: Double(second)))
        }
        let sample = try #require(widgets.sample(for: "cpu.total"))
        let chart = try #require(sample.chart(seconds: 300))
        #expect(chart.points.first?.at == start.addingTimeInterval(300) && chart.points.last?.at == start.addingTimeInterval(600))
        #expect(chart.points.count == 151)
        #expect(sample.history.count == 151, "older points are dropped")
        #expect(sample.chart(seconds: 60)?.points.count == 31)
    }

    @Test func aNewChartCoversItsWholeWindow() throws {
        var sample = MetricSample(value: 1)
        sample.record(1, at: start, keeping: 300)
        let chart = try #require(sample.chart(seconds: 300))
        #expect(chart.range == start.addingTimeInterval(-300)...start)
    }

    @Test func aClockSetBackStartsAgain() {
        var sample = MetricSample(value: 1)
        sample.record(1, at: start, keeping: 300)
        sample.record(2, at: start.addingTimeInterval(-3600), keeping: 300)
        sample.record(3, at: start.addingTimeInterval(-3598), keeping: 300)
        #expect(sample.history.map(\.value) == [2, 3])
    }

    @Test func anOlderMacStillGetsPoints() {
        let widgets = LiveWidgets()
        for second in 0..<3 {
            widgets.apply(MetricsSnapshot(capturedAt: start.addingTimeInterval(Double(second)), values: [
                MetricValue(id: "cpu.total", value: .percent(1), source: "test"),
            ]))
        }
        #expect(widgets.sample(for: "cpu.total")?.history.count == 3)
    }
}

@Suite("LiveWidgets: switching Macs")
@MainActor
struct SwitchingMacsTests {
    let mute = ActionRef(op: "audio.setMute", params: ["muted": .controlValue])

    @Test func aQueuedActionNeverReachesTheNextMac() async {
        let widgets = LiveWidgets()
        let first = FakeWidgetSession(holdsCalls: true), second = FakeWidgetSession()
        await widgets.connected(to: first, capabilities: [capability("audio.setMute")])
        widgets.perform(mute, controlValue: .bool(true), row: nil)
        widgets.perform(mute, controlValue: .bool(false), row: nil)      // waits behind the first
        #expect(await eventually { await first.calls.count == 1 })

        widgets.reset()
        await widgets.connected(to: second, capabilities: [capability("audio.setMute")])
        await first.answer()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await first.calls.count == 1)
        #expect(await second.calls.isEmpty)
        #expect(!widgets.isPending("audio.setMute") && widgets.actionState("audio.setMute", rowID: nil) == .idle)
    }

    @Test func aLateFailureIsNotShownForTheNextMac() async {
        let widgets = LiveWidgets()
        let first = FakeWidgetSession(holdsCalls: true)
        await widgets.connected(to: first, capabilities: [capability("audio.setMute")])
        widgets.perform(mute, controlValue: .bool(true), row: nil)
        #expect(await eventually { await first.calls.count == 1 })
        widgets.reset()
        await first.answer(.timedOut)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(widgets.lastActionError == nil)
    }

    @Test func nothingOfTheOldMacStays() async {
        let widgets = LiveWidgets()
        await widgets.connected(to: FakeWidgetSession(), capabilities: [capability("processes.quit", confirms: true)])
        widgets.macName = "Studio Mac"
        widgets.apply(MetricsSnapshot(capturedAt: Date(), values: [
            MetricValue(id: "memory.pressure", value: .level("critical"), source: "test"),
            MetricValue(id: "cpu.total", value: .percent(5), source: "test"),
        ]))
        widgets.applyState(StateSnapshot(values: ["audio.volume": .number(5)]))
        widgets.perform(ActionRef(op: "processes.quit"), controlValue: nil, row: nil)
        #expect(widgets.confirmationRequest != nil && widgets.state(for: "memory.pressure") == .text("critical"))

        widgets.reset()
        #expect(widgets.confirmationRequest == nil && widgets.macName == nil)
        #expect(widgets.state(for: "memory.pressure") == nil && widgets.state(for: "audio.volume") == nil)
        #expect(widgets.sample(for: "cpu.total") == nil && !widgets.isAvailable("processes.quit"))
    }
}
