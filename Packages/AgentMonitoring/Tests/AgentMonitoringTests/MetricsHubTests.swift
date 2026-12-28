import AgentRuntime
import BridgeProtocol
import BridgeTestSupport
import Foundation
import Testing
@testable import AgentMonitoring

private func request(_ op: OperationID, _ groups: [MetricGroup], _ profile: SamplingProfile = .balanced) throws -> IncomingMessage {
    try OperationRegistry.v1.decode(BridgeJSON.encode(Envelope.request(op, MetricsSubscription(groups: groups, profile: profile))))
}

private let context = RequestContext(principal: .localUser, deviceID: nil, grants: [], requestID: UUID(), instanceID: UUID(), deadline: nil)

/// Lets sampler tasks reach their sleep before time moves.
private func settle(_ clock: ManualClock, sleepers: Int) async {
    for _ in 0..<2000 where clock.sleeperCount < sleepers { await Task.yield() }
}

@Suite("MetricsHub (docs 4.8, 4.9)", .serialized)
struct MetricsHubTests {
    @Test func moduleIsLinked() { #expect(AgentMonitoringModule.name == "AgentMonitoring") }

    @Test func subscribeStartsWithValuesThenStreams() async throws {
        let clock = ManualClock(now: 0)
        let hub = MetricsHub(reader: SimulatedMetricReader(), clock: clock)
        let stream = try await hub.subscribe(try request(.metricsSubscribe, [.cpu]), context: context)
        let first = try #require(stream.first as? MetricsSnapshot)
        #expect(first.values.map(\.id) == ["cpu.total"])
        await settle(clock, sleepers: 1)
        #expect(await hub.activeSamplers == [.cpu: 2])
        clock.advance(by: 2)
        var iterator = stream.events.makeAsyncIterator()
        let next = try #require(await iterator.next() as? MetricsSnapshot)
        #expect(next.values.first?.value != first.values.first?.value, "a new sample")
    }

    @Test func fastestProfileWinsAndSamplersStopWhenNobodyListens() async throws {
        let clock = ManualClock(now: 0)
        let hub = MetricsHub(reader: SimulatedMetricReader(), clock: clock)
        var slow: OperationStream? = try await hub.subscribe(try request(.metricsSubscribe, [.cpu], .lowPower), context: context)
        #expect(await hub.activeSamplers[.cpu] == 5)
        var fast: OperationStream? = try await hub.subscribe(try request(.metricsSubscribe, [.cpu, .memory], .highDetail), context: context)
        #expect(await hub.activeSamplers == [.cpu: 1, .memory: 1], "one sampler per group, at the fastest rate")
        fast = nil
        for _ in 0..<200 where await hub.subscriberCount > 1 { await Task.yield(); try? await Task.sleep(for: .milliseconds(5)) }
        #expect(await hub.activeSamplers == [.cpu: 5], "back to the slow rate; memory stopped")
        slow = nil
        for _ in 0..<200 where await hub.subscriberCount > 0 { await Task.yield(); try? await Task.sleep(for: .milliseconds(5)) }
        #expect(await hub.activeSamplers.isEmpty)
        _ = (slow, fast)
    }

    @Test func slowClientsGetTheNewestNotABacklog() async throws {
        let clock = ManualClock(now: 0)
        let hub = MetricsHub(reader: SimulatedMetricReader(), clock: clock)
        let stream = try await hub.subscribe(try request(.metricsSubscribe, [.cpu], .highDetail), context: context)
        for _ in 0..<10 {
            await settle(clock, sleepers: 1)
            clock.advance(by: 1)
            for _ in 0..<50 { await Task.yield() }
        }
        var iterator = stream.events.makeAsyncIterator()
        let newest = try #require(await iterator.next() as? MetricsSnapshot)
        // The 11th reading (1 at subscribe + 10 samples) of the simulated wave.
        let expected = 50 + 30 * sin(11.0 / 3)
        if case let .percent(value) = newest.values.first?.value { #expect(abs(value - expected) < 0.0001) } else { Issue.record("no cpu") }
    }

    /// A snapshot repeats the other groups' values; their times say so.
    @Test func eachGroupKeepsItsOwnSampleTime() async throws {
        let clock = ManualClock(now: 0)
        let hub = MetricsHub(reader: SimulatedMetricReader(), clock: clock)
        let stream = try await hub.subscribe(try request(.metricsSubscribe, [.cpu, .memory]), context: context)
        let first = try #require((stream.first as? MetricsSnapshot)?.sampledAt)
        #expect(Set(first.keys) == ["cpu", "memory"])
        await hub.sampleNow(.cpu)
        var iterator = stream.events.makeAsyncIterator()
        let next = try #require((await iterator.next() as? MetricsSnapshot)?.sampledAt)
        #expect(try #require(next["cpu"]) > (try #require(first["cpu"])))
        #expect(next["memory"] == first["memory"])
    }

    @Test func snapshotAndInvalidRequests() async throws {
        let hub = MetricsHub(reader: SimulatedMetricReader(), clock: ManualClock(now: 0))
        let snapshot = try #require(try await hub.handle(try request(.metricsSnapshot, [.memory]), context: context) as? MetricsSnapshot)
        #expect(Set(snapshot.values.map(\.id)) == ["memory.used", "memory.total"])
        await #expect(throws: WireError.self) { _ = try await hub.subscribe(try request(.metricsSubscribe, []), context: context) }
    }

    @Test func realReadersOnThisMac() async throws {
        let reader = SystemMetricReader()
        #expect(reader.read(.cpu).first?.availability == .unsupported, "CPU needs two samples")
        try await Task.sleep(for: .milliseconds(300))
        let cpu = reader.read(.cpu)
        guard case let .percent(total)? = cpu.first(where: { $0.id == "cpu.total" })?.value else { Issue.record("no cpu.total"); return }
        #expect((0...100).contains(total))
        let memory = reader.read(.memory)
        guard case let .bytes(used)? = memory.first(where: { $0.id == "memory.used" })?.value,
              case let .bytes(total)? = memory.first(where: { $0.id == "memory.total" })?.value else { Issue.record("no memory"); return }
        #expect(used > 0 && used <= total)
        #expect(reader.read(.thermal).first?.value != nil)
    }
}

@Suite("Monitoring widgets")
struct MonitoringWidgetTests {
    @Test func allWidgetsValidateForRendererLevel1() throws {
        let message = try UICatalog.encoding(WidgetCatalog(catalogVersion: 1, widgets: MonitoringWidgets.all))
        let report = CatalogLoader.load(Data(try #require(message.definition).utf8), rendererLevel: 1)
        #expect(report.catalogError == nil)
        for widget in report.widgets {
            // Ready, or the fallback of a widget made for a newer renderer.
            guard widget.node(for: .medium) != nil else { Issue.record("\(widget.id): \(widget.status)"); continue }
            #expect(widget.warnings.isEmpty, "\(widget.id): \(widget.warnings)")
        }
    }

    @Test func everyBoundMetricBelongsToAGroup() {
        #expect(MonitoringWidgets.group(of: "net.rx") == .network)
        #expect(MonitoringWidgets.group(of: "bogus") == nil)
    }
}

@Suite("Overhead (docs 1.8)", .serialized)
struct OverheadTests {
    /// Reads every group as the Balanced profile would over 30 s (CPU,
    /// memory and network every 2 s; disk, power and thermal every 30 s) and
    /// checks the CPU used stays under the 2% target with room to spare.
    @Test func balancedSamplingCostsUnderTwoPercent() {
        let reader = SystemMetricReader()
        for group in MetricGroup.known { _ = reader.read(group) }      // warm up the delta state
        let start = ProcessCost.cpuSeconds
        for second in stride(from: 0, to: 30, by: 2) {
            for group in [MetricGroup.cpu, .memory, .network] { _ = reader.read(group) }
            if second == 0 { for group in [MetricGroup.disk, .power, .thermal] { _ = reader.read(group) } }
        }
        let percent = (ProcessCost.cpuSeconds - start) / 30 * 100
        #expect(percent < 2, "Balanced sampling would use \(percent)% of one core")
    }

    @Test func perCoreAndPerInterfaceValues() async throws {
        let reader = SystemMetricReader()
        _ = reader.read(.cpu)
        _ = reader.read(.network)
        try await Task.sleep(for: .milliseconds(300))
        let cpu = reader.read(.cpu)
        let cores = cpu.filter { $0.id.hasPrefix("cpu.core.") }
        guard case let .count(count)? = cpu.first(where: { $0.id == "cpu.cores" })?.value else { Issue.record("no core count"); return }
        #expect(cores.count == count)
        let network = reader.read(.network)
        #expect(network.contains { $0.id == "net.rx" })
    }
}
