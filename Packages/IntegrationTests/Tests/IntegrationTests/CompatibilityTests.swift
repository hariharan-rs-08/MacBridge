import AgentCatalog
import AgentMonitoring
import AgentServer
import BridgeProtocol
import BridgeTestSupport
import BridgeTransport
import Foundation
import Network
import Testing
@testable import CompanionSession

/// docs 4.16: "CI runs fixture tests for every supported companion version
/// against the current agent". Each released companion leaves its frames in
/// Compatibility/companion-<version>/ (written once with
/// MACBRIDGE_WRITE_FIXTURES=1, never edited); they are replayed here over
/// real TLS against today's agent.
@Suite("Companion compatibility", .serialized)
struct CompatibilityTests {
    static let released = ["companion-0.1.0"]
    static let frames = ["1-session.hello", "2-capabilities.list", "3-ui.catalog", "4-metrics.subscribe"]

    static func folder(_ release: String) -> URL {
        Bundle.module.url(forResource: "Compatibility", withExtension: nil)!.appendingPathComponent(release)
    }

    @Test(arguments: released)
    func olderCompanionStillWorks(_ release: String) async throws {
        let registry = InMemoryDeviceRegistry([
            DeviceRecord(id: UUID(), pin: TestIdentities.load(.device).pin, name: "Old iPhone", platform: "iOS", model: "iPhone",
                         pairedAt: Date(), grants: ["system.metrics.read"], usbLinkKey: Data(count: 32)),
        ])
        let agent = try await TestAgent.start(registry: registry)
        await agent.server.router.register(MetricsHub(reader: SimulatedMetricReader()))
        await agent.server.router.register(try CatalogHandler(widgets: MonitoringWidgets.all))

        let queue = DispatchQueue(label: "test.compat")
        let parameters = BridgeTLS.clientParameters(identity: TestIdentities.load(.device).identity, agentPin: agent.server.pin, queue: queue)
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: agent.port)!, using: parameters)
        #expect(await Connector.open(connection, queue: queue, timeout: 3) == .ready)
        let framed = NWFramedConnection(connection: connection, queue: queue)
        var iterator = framed.frames.makeAsyncIterator()
        defer { framed.close() }

        for name in Self.frames {
            let frame = try Data(contentsOf: Self.folder(release).appendingPathComponent("\(name).json"))
            try await framed.send(frame)
            if name == "1-session.hello" { try await framed.raiseLimit() }
            // Skip heartbeats; the next response must answer this request without an error.
            var answer: IncomingMessage?
            while answer == nil {
                guard let next = try await iterator.next() else { break }
                let message = try OperationRegistry.v1.decode(next)
                if message.header.kind == .response { answer = message }
            }
            let response = try #require(answer, "\(release) \(name): no response")
            #expect(response.header.error == nil, "\(release) \(name): \(String(describing: response.header.error))")
        }
        await agent.server.stop()
    }

    /// Writes this build's frames as the fixture of a new companion release.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MACBRIDGE_WRITE_FIXTURES"] == "1"))
    func writeCurrentCompanionFrames() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Compatibility/companion-0.1.0")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func write<B: BridgeBody>(_ name: String, _ op: OperationID, _ body: B, id: String) throws {
            var envelope = Envelope.request(op, body)
            envelope.id = UUID(uuidString: id)!
            envelope.sentAt = Date(timeIntervalSince1970: 1_800_000_000)
            try BridgeJSON.encode(envelope).write(to: folder.appendingPathComponent("\(name).json"))
        }
        try write("1-session.hello", .sessionHello,
                  Hello(protocolVersions: VersionRange(1...1), rendererLevel: 1, primitives: UINode.level1Types.sorted(),
                        locale: "en_IN", appVersion: "0.1.0"), id: "0C000001-0000-4000-8000-000000000001")
        try write("2-capabilities.list", .capabilitiesList, Empty(), id: "0C000001-0000-4000-8000-000000000002")
        try write("3-ui.catalog", .uiCatalog, UICatalogRequest(rendererLevel: 1), id: "0C000001-0000-4000-8000-000000000003")
        try write("4-metrics.subscribe", .metricsSubscribe, MetricsSubscription(groups: [.cpu, .memory]), id: "0C000001-0000-4000-8000-000000000004")
    }
}
