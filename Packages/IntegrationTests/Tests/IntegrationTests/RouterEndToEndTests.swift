import AgentRuntime
import AgentServer
import BridgeProtocol
import BridgeTestSupport
import Foundation
import Testing
@testable import CompanionSession

struct Note: BridgeBody { var text: String }

extension OperationID {
    static let noteRead: OperationID = "note.read"
    static let noteWrite: OperationID = "note.write"
}

/// The v1 operations plus two test operations.
let noteRegistry = OperationRegistry(OperationRegistry.v1.operations.compactMap { OperationRegistry.v1[$0] } + [
    OperationSpec(.noteRead, request: Empty.self, response: Note.self, idempotent: true),
    OperationSpec(.noteWrite, request: Note.self, response: Note.self, idempotent: false),
])

actor NoteHandler: OperationHandler {
    nonisolated let policies = [
        OperationPolicy(.noteRead, kind: .read, permission: nil),
        OperationPolicy(.noteWrite, kind: .command, permission: "note.write"),
    ]
    private(set) var text = ""
    private(set) var writes = 0

    func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        if let note = request.body(as: Note.self) {
            writes += 1
            text = note.text
        }
        return Note(text: text)
    }
}

/// The router behind a real session (docs 4.7).
@Suite("Router end to end", .serialized)
struct RouterEndToEndTests {
    @Test func grantsRevocationAndIdempotencyOverTLS() async throws {
        let agent = try await TestAgent.start(operations: noteRegistry)
        let notes = NoteHandler()
        await agent.server.router.register(notes)
        let mac = try await Companion.pair(with: agent)
        let session = Companion.session(mac, operations: noteRegistry)
        await session.start()
        #expect(await eventually { await session.state.isConnected })

        // Listed, but the write needs a grant this device doesn't have yet.
        let list = try await session.request(.capabilitiesList, Empty(), as: CapabilityList.self)
        #expect(list.capabilities.first { $0.id == .noteWrite }?.availability == .permissionRequired)
        await #expect(throws: CompanionSession.RequestError.self) {
            _ = try await session.request(.noteWrite, Note(text: "hi"), as: Note.self)
        }

        // Granted on the Mac: works on the next request, no reconnect.
        var record = try #require(await agent.registry.device(id: mac.deviceID))
        record.grants.append("note.write")
        await agent.registry.add(record)
        let key = UUID()
        #expect(try await session.request(.noteWrite, Note(text: "hello"), as: Note.self, idem: key).text == "hello")
        #expect(try await session.request(.noteWrite, Note(text: "again"), as: Note.self, idem: key).text == "hello")
        #expect(await notes.writes == 1, "the repeated key didn't run twice")
        #expect(try await session.request(.noteRead, Empty(), as: Note.self).text == "hello")

        await session.disconnect()
        await agent.server.stop()
    }
}
