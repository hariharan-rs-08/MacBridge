import AgentAutomation
import AgentCapabilities
import AgentRuntime
import AgentServer
import BridgeProtocol
import BridgeTestSupport
import Foundation
import Testing
@testable import CompanionSession

/// Phase 6 end to end (FR-10, docs 6.8, 6.9): the engine runs steps through
/// the real router; a device edits and runs automations over TLS.
@Suite("Automation end to end", .serialized)
struct AutomationFlowTests {
    struct Setup {
        let agent: TestAgent
        let engine: AutomationEngine
        let system: FakeSystemControls
        let mac: PairedMac
    }

    func setUp(grants: [PermissionID]) async throws -> Setup {
        let agent = try await TestAgent.start()
        let system = FakeSystemControls()
        await agent.server.router.register(ControlsHandler(controls: system, settings: { ControlSettings() }))
        let registry = agent.registry
        let engine = AutomationEngine(storage: InMemoryAutomationStorage(), hooks: AutomationEngine.Hooks(grants: { owner in
            guard let id = UUID(uuidString: owner), let record = await registry.device(id: id), !record.revoked else { return nil }
            return Set(record.grants)
        }))
        await agent.server.router.register(engine)
        await engine.attach(agent.server.router)
        let mac = try await Companion.pair(with: agent)
        var record = try #require(await agent.registry.device(id: mac.deviceID))
        record.grants = grants
        await agent.registry.add(record)
        return Setup(agent: agent, engine: engine, system: system, mac: mac)
    }

    @Test func aDeviceOwnedAutomationRunsWithItsUnattendedGrant() async throws {
        let s = try await setUp(grants: [.automationManage, .mediaControl, .unattended(.mediaControl)])
        let session = Companion.session(s.mac)
        await session.start()
        #expect(await eventually { await session.state.isConnected })
        let automation = Automation(name: "Quiet", owner: "", trigger: .event("macWoke"),
                                    steps: [AutomationStep(op: .audioSetVolume, params: ["value": .number(15)])])
        _ = try await session.request(.automationsSave, automation, as: AutomationSaved.self)
        #expect(await s.engine.all.first?.owner == s.mac.deviceID.uuidString, "the saving device owns it")

        await s.engine.event("macWoke")
        #expect(await eventually { s.system.calls.contains("volume 15") }, "the step ran through the router")
        await session.disconnect()
        await s.agent.server.stop()
    }

    @Test func withoutTheUnattendedGrantNothingRuns() async throws {
        let s = try await setUp(grants: [.automationManage, .mediaControl])
        try await s.engine.save(Automation(name: "Quiet", owner: "", trigger: .event("macWoke"),
                                           steps: [AutomationStep(op: .audioSetVolume, params: ["value": .number(15)])]),
                                by: s.mac.deviceID.uuidString)
        await s.engine.event("macWoke")
        #expect(await eventually { await s.engine.history.first?.outcome == "refused" })
        #expect(s.system.calls.isEmpty)
        await s.agent.server.stop()
    }

    @Test func revokingTheDeviceStopsItsAutomations() async throws {
        let s = try await setUp(grants: [.automationManage, .mediaControl, .unattended(.mediaControl)])
        try await s.engine.save(Automation(name: "Quiet", owner: "", trigger: .event("macWoke"),
                                           steps: [AutomationStep(op: .audioSetVolume, params: ["value": .number(15)])]),
                                by: s.mac.deviceID.uuidString)
        await s.agent.server.revoke(s.mac.deviceID)
        await s.engine.event("macWoke")
        #expect(await eventually { await s.engine.history.first?.outcome == "refused" })
        #expect(await s.engine.all.first?.enabled == false)
        #expect(s.system.calls.isEmpty)
        await s.agent.server.stop()
    }

    @Test func aSignedWebhookStartsItsAutomation() async throws {
        let s = try await setUp(grants: [])
        let hook = WebhookListener.Hook()
        try await s.engine.save(Automation(name: "From CI", owner: "", trigger: .webhook(hookID: hook.id),
                                           steps: [AutomationStep(op: .notificationsPost, params: ["title": .string("Deployed")])]),
                                by: Automation.localOwner)
        let engine = s.engine
        let listener = WebhookListener(hooks: { [hook] }, fire: { await engine.webhook($0) })
        let port = try await listener.start(port: 0)
        defer { listener.stop() }
        let stamp = String(Int(Date().timeIntervalSince1970))
        let body = Data("{}".utf8)
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/hooks/\(hook.id.uuidString)")!)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(stamp, forHTTPHeaderField: "X-MacBridge-Timestamp")
        request.setValue(WebhookListener.signature(secret: hook.secret, timestamp: stamp, body: body), forHTTPHeaderField: "X-MacBridge-Signature")
        let (_, response) = try await URLSession.shared.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 204)
        #expect(await eventually { await s.engine.alertHistory.first?.title == "Deployed" })
        await s.agent.server.stop()
    }
}
