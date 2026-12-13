import AgentMonitoring
import AgentServer
import BridgeProtocol
import BridgeTestSupport
import Foundation
import Testing
@testable import CompanionSession

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func add() { lock.withLock { value += 1 } }
    var count: Int { lock.withLock { value } }
}

/// Subscriptions over TLS (docs 4.3, 4.8, 5.5).
@Suite("Streaming end to end", .serialized)
struct StreamingEndToEndTests {
    @Test func metricsResumeAfterTheMacRestarts() async throws {
        let registry = InMemoryDeviceRegistry()
        let agentID = UUID()
        let first = try await TestAgent.start(registry: registry, agentID: agentID)
        await first.server.router.register(MetricsHub(reader: SimulatedMetricReader()))
        let mac = try await Companion.pair(with: first)
        let session = Companion.session(mac)
        await session.start()
        #expect(await eventually { await session.state.isConnected })

        let received = Counter()
        let listener = Task {
            for await message in await session.subscribe(.metricsSubscribe, MetricsSubscription(groups: [.cpu], profile: .highDetail)) {
                if message.body(as: MetricsSnapshot.self) != nil { received.add() }
            }
        }
        #expect(await eventually(5) { received.count >= 2 }, "first answer and at least one event")

        await first.server.stop(.restarting)
        let second = try await TestAgent.start(registry: registry, agentID: agentID, port: first.port)
        await second.server.router.register(MetricsHub(reader: SimulatedMetricReader()))
        let before = received.count
        let started = Date()
        #expect(await eventually(5) { received.count >= before + 2 }, "the subscription came back by itself")
        #expect(Date().timeIntervalSince(started) < 5, "live data within 5 s (docs 1.8)")
        listener.cancel()
        await session.disconnect()
        await second.server.stop()
    }

    @Test func cancellingStopsTheAgentsSampler() async throws {
        let agent = try await TestAgent.start()
        let hub = MetricsHub(reader: SimulatedMetricReader())
        await agent.server.router.register(hub)
        let mac = try await Companion.pair(with: agent)
        let session = Companion.session(mac)
        await session.start()
        #expect(await eventually { await session.state.isConnected })
        let listener = Task {
            for await _ in await session.subscribe(.metricsSubscribe, MetricsSubscription(groups: [.memory])) {}
        }
        #expect(await eventually { await hub.subscriberCount == 1 })
        listener.cancel()
        #expect(await eventually { await hub.subscriberCount == 0 }, "the cancel reached the Mac")
        #expect(await hub.activeSamplers.isEmpty)
        await session.disconnect()
        await agent.server.stop()
    }

    @Test func withoutTheGrantTheSubscriptionIsRefused() async throws {
        let agent = try await TestAgent.start()
        await agent.server.router.register(MetricsHub(reader: SimulatedMetricReader()))
        let mac = try await Companion.pair(with: agent)
        var record = try #require(await agent.registry.device(id: mac.deviceID))
        record.grants = []
        await agent.registry.add(record)
        let session = Companion.session(mac)
        await session.start()
        #expect(await eventually { await session.state.isConnected })
        var refusal: ErrorCode?
        for await message in await session.subscribe(.metricsSubscribe, MetricsSubscription(groups: [.cpu])) {
            refusal = message.header.error?.code
        }
        #expect(refusal == .permissionNotGranted)
        await session.disconnect()
        await agent.server.stop()
    }
}
