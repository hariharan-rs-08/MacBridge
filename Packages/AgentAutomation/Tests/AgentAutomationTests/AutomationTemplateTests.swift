import AgentRuntime
import BridgeProtocol
import BridgeTestSupport
import Foundation
import Testing
@testable import AgentAutomation

/// Knows every operation a template uses.
private final class TemplateInvoker: OperationInvoker, @unchecked Sendable {
    func permission(for op: OperationID) async -> PermissionID?? {
        switch op {
        case .audioSetVolume, .audioSetMute: .some(.mediaControl)
        default: nil
        }
    }
    func invoke(_ op: OperationID, params: [String: ParamValue], principal: Principal, grants: Set<PermissionID>) async -> WireError? { nil }
}

private func request<B: BridgeBody>(_ op: OperationID, _ body: B) throws -> IncomingMessage {
    try OperationRegistry.v1.decode(BridgeJSON.encode(Envelope.request(op, body)))
}

private func context(_ device: UUID) -> RequestContext {
    RequestContext(principal: .device(device), deviceID: device, grants: [.automationManage], requestID: UUID(), instanceID: UUID(), deadline: nil)
}

@Suite("New Automation templates")
struct AutomationTemplateTests {
    @Test func listIsNonEmptyWithUniqueIDs() {
        let ids = AutomationTemplates.list.map(\.id)
        #expect(!ids.isEmpty)
        #expect(Set(ids).count == ids.count)
        #expect(AutomationTemplates.list.allSatisfy { !$0.name.isEmpty && !$0.summary.isEmpty && !$0.symbol.isEmpty })
    }

    @Test func everyTemplateMatchesItsTriggerKind() {
        for template in AutomationTemplates.all {
            let automation = template.make()
            #expect(automation.name == template.summary.name)
            #expect((automation.trigger != .manual) == template.summary.isAutomatic)
            #expect(automation.steps.count <= Automation.maxSteps && !automation.steps.isEmpty)
        }
    }

    @Test func everyTemplateIsValid() async {
        let engine = AutomationEngine(storage: InMemoryAutomationStorage(), hooks: AutomationEngine.Hooks(grants: { _ in [] }),
                                      clock: ManualClock(now: 0))
        await engine.attach(TemplateInvoker())
        for template in AutomationTemplates.all {
            let problem = await engine.problem(with: template.make())
            #expect(problem == nil, "\(template.summary.id): \(problem ?? "")")
        }
    }

    @Test func templatesAreReadAndCreatedThroughTheEngine() async throws {
        let engine = AutomationEngine(storage: InMemoryAutomationStorage(), hooks: AutomationEngine.Hooks(grants: { _ in [] }),
                                      clock: ManualClock(now: 0))
        await engine.attach(TemplateInvoker())
        let phone = UUID()
        let list = try #require(try await engine.handle(try request(.automationTemplates, Empty()), context: context(phone)) as? AutomationTemplateList)
        #expect(list.templates == AutomationTemplates.list)

        let id = try #require(list.templates.first?.id)
        let created = try #require(try await engine.handle(try request(.automationCreateFromTemplate, CreateFromTemplate(templateID: id)),
                                                           context: context(phone)) as? AutomationCreated)
        let saved = try #require(await engine.all.first { $0.id == created.id })
        #expect(saved.owner == phone.uuidString && saved.revision == created.revision)

        await #expect(throws: WireError.self) {
            _ = try await engine.handle(try request(.automationCreateFromTemplate, CreateFromTemplate(templateID: "nope")), context: context(phone))
        }
    }

    @Test func templateOperationsNeedTheRightTier() {
        let policies = AutomationEngine(storage: InMemoryAutomationStorage(), hooks: AutomationEngine.Hooks(grants: { _ in [] })).policies
        #expect(policies.first { $0.op == .automationTemplates }?.kind == .read)
        #expect(policies.first { $0.op == .automationCreateFromTemplate }?.permission == .automationManage)
        #expect(AutomationEngine.forbiddenSteps.contains(.automationCreateFromTemplate))
    }
}
