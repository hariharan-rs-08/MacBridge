import AgentServer
import BridgeProtocol
import BridgeSecurity
import BridgeTestSupport
import BridgeTransport
import Foundation
import Network
import Testing
@testable import CompanionSession

/// Pre-authentication limits over real TLS (docs 6.11).
@Suite("Pre-auth limits end to end", .serialized)
struct LimitsEndToEndTests {
    private func rawConnect(_ agent: TestAgent, queue: DispatchQueue) -> NWConnection {
        let parameters = BridgeTLS.clientParameters(identity: TestIdentities.load(.stranger).identity, agentPin: agent.server.pin, queue: queue)
        return NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: agent.port)!, using: parameters)
    }

    @Test func fifthUnauthenticatedConnectionFromOneAddressIsRefused() async throws {
        let agent = try await TestAgent.start()
        let queue = DispatchQueue(label: "test.flood")
        var open: [NWConnection] = []
        for _ in 0..<4 {
            let connection = rawConnect(agent, queue: queue)
            #expect(await Connector.open(connection, queue: queue, timeout: 3) == .ready)
            open.append(connection)
        }
        let fifth = rawConnect(agent, queue: queue)
        #expect(await Connector.open(fifth, queue: queue, timeout: 2) == .failed)

        // Closing one frees a place.
        open.removeFirst().cancel()
        try await Task.sleep(for: .milliseconds(200))
        let again = rawConnect(agent, queue: queue)
        #expect(await Connector.open(again, queue: queue, timeout: 3) == .ready)
        for connection in open + [again] { connection.cancel() }
        await agent.server.stop()
    }

    @Test func authenticatedSessionsDontCountAgainstTheLimit() async throws {
        let agent = try await TestAgent.start()
        let mac = try await Companion.pair(with: agent)
        var sessions: [CompanionSession] = []
        for _ in 0..<6 {
            let session = Companion.session(mac)
            await session.start()
            #expect(await eventually { await session.state.isConnected })
            sessions.append(session)
        }
        #expect(await agent.server.authenticatedSessionCount() == 6)
        for session in sessions { await session.disconnect() }
        await agent.server.stop()
    }

    @Test func sixthClaimInAMinuteIsRateLimited() async throws {
        let agent = try await TestAgent.start()
        _ = await agent.server.pairing.open()
        for attempt in 1...6 {
            do {
                _ = try await PairingClient.pair(payload: agent.payload(code: .random()), identity: TestIdentities.load(.device).identity,
                                                 device: Companion.device) { _ in }
                Issue.record("a wrong code paired")
            } catch let error {
                #expect(error == (attempt <= 5 ? .refused(.pairCodeInvalid) : .refused(.rateLimited)), "attempt \(attempt)")
            }
        }
        await agent.server.stop()
    }
}
