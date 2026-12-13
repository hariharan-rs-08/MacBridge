import AgentServer
import BridgeDiscovery
import BridgeTestSupport
import Foundation
import Network
import Testing
@testable import CompanionSession

/// Bonjour (docs 5.1).
@Suite("Discovery end to end", .serialized)
struct DiscoveryEndToEndTests {
    /// The agent's advert resolves, and a paired Mac whose stored address is
    /// wrong still connects through it. Resolution works for any process.
    @Test func sessionConnectsThroughTheBonjourService() async throws {
        let name = "MacBridge Test \(UUID().uuidString.prefix(6))"
        let agent = try await TestAgent.start(advertiseAs: name)
        var paired = try await Companion.pair(with: agent)
        paired.hosts = ["10.255.255.1"]
        let session = Companion.session(paired)
        await session.discovered(.service(name: name, type: BridgeService.type, domain: "local.", interface: nil))
        await session.start()
        #expect(await eventually(8) { await session.state.isConnected })
        await session.disconnect()
        await agent.server.stop()
    }

    /// Browsing: macOS Local Network privacy hides browse results from
    /// unsigned command-line test binaries (found while building this), so
    /// this runs only on request, MACBRIDGE_BONJOUR_TESTS=1, from a process
    /// allowed to use the local network. The apps cover it on devices (test guide 1.6).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MACBRIDGE_BONJOUR_TESTS"] == "1"))
    func browserFindsTheAgent() async throws {
        let name = "MacBridge Test \(UUID().uuidString.prefix(6))"
        let agent = try await TestAgent.start(advertiseAs: name)
        let browser = MacBrowser()
        browser.start()
        defer { browser.stop() }
        let agentID = agent.agentID
        let found = await firstResult(within: 10) { () -> DiscoveredMac? in
            for await state in browser.updates {
                if case let .browsing(macs) = state, let mac = macs.first(where: { $0.advert.agentID == agentID }) { return mac }
            }
            return nil
        }
        let mac = try #require(found, "the agent was not found on Bonjour")
        #expect(mac.name == name && mac.advert.protocolMin == 1)
        await agent.server.stop()
    }
}

/// The operation's result, or nil after `seconds`.
func firstResult<T: Sendable>(within seconds: TimeInterval, _ operation: @escaping @Sendable () async -> T?) async -> T? {
    await withTaskGroup(of: T?.self) { group in
        group.addTask { await operation() }
        group.addTask { try? await Task.sleep(for: .seconds(seconds)); return nil }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}
