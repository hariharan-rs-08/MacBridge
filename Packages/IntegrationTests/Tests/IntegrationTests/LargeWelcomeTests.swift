import AgentRuntime
import AgentServer
import BridgeProtocol
import BridgeTestSupport
import Foundation
import Testing
@testable import CompanionSession

/// Many operations, so the welcome (which lists every capability) is larger
/// than the 4 KiB pre-authentication frame limit.
private let bulkOperations: [OperationID] = (0..<60).map { OperationID(rawValue: "bulk.operation\($0)") }

private let bulkRegistry = OperationRegistry(OperationRegistry.v1.operations.compactMap { OperationRegistry.v1[$0] }
    + bulkOperations.map { OperationSpec($0, request: Empty.self, response: Empty.self, idempotent: true) })

private actor BulkHandler: OperationHandler {
    nonisolated let policies = bulkOperations.map { OperationPolicy($0, kind: .read, permission: nil) }

    func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        Empty()
    }
}

/// Found on a real Mac with 30 capabilities: its 5.4 KB welcome was refused
/// by the companion's pre-authentication limit, so every session dropped
/// right after the hello.
@Suite("A welcome larger than 4 KiB", .serialized)
struct LargeWelcomeTests {
    @Test func theCompanionAcceptsAWelcomeOver4KiB() async throws {
        let agent = try await TestAgent.start(operations: bulkRegistry)
        await agent.server.router.register(BulkHandler())
        let mac = try await Companion.pair(with: agent)
        let session = Companion.session(mac, operations: bulkRegistry)
        await session.start()
        #expect(await eventually { await session.state.isConnected }, "connected despite the large welcome")
        let welcome = try #require(await session.welcome)
        #expect(welcome.capabilities.count > bulkOperations.count)
        #expect(try JSONEncoder().encode(welcome).count > 4 * 1024, "the test really sends more than 4 KiB")
        try await Task.sleep(for: .milliseconds(500))
        #expect(await session.state.isConnected, "and stays connected")
        await session.disconnect()
        await agent.server.stop()
    }
}
