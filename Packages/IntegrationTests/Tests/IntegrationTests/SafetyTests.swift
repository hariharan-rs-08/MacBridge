import AgentCapabilities
import AgentCatalog
import AgentMonitoring
import AgentRuntime
import AgentServer
import BridgeProtocol
import Foundation
import Testing

/// Phase 3 exit criteria (roadmap): no general shell endpoint; every
/// command is authorized.
@Suite("Safety rules")
struct SafetyTests {
    static let handlers: [any OperationHandler] = [
        MetricsHub(reader: SimulatedMetricReader()),
        ControlsHandler(controls: FakeSystemControls(), settings: { ControlSettings() }),
        try! CatalogHandler(widgets: []),
        GrantRequests { _ in },
        StateHub(),
        DashboardsHandler(folder: FileManager.default.temporaryDirectory) { [] },
    ]

    /// Commands any paired session may send (docs 4.3: dashboards belong to
    /// every device of the Mac). Reviewed list: anything else needs a grant.
    static let anySessionCommands: Set<OperationID> = [.dashboardsSave, .dashboardsDelete]

    @Test func noShellLikeOperationExists() {
        let words = ["shell", "exec", "script", "eval", "spawn", "terminal", "command.run"]
        for op in OperationRegistry.v1.operations {
            #expect(!words.contains { op.rawValue.lowercased().contains($0) }, "\(op) looks like a shell endpoint")
        }
    }

    @Test func everyCommandNeedsAPermission() {
        for handler in Self.handlers {
            for policy in handler.policies where policy.kind == .command && !Self.anySessionCommands.contains(policy.op) {
                #expect(policy.permission != nil, "\(policy.op) is a command without a permission")
            }
        }
    }

    @Test func everyRegisteredOperationIsInTheProtocol() {
        for handler in Self.handlers {
            for policy in handler.policies {
                #expect(OperationRegistry.v1[policy.op] != nil, "\(policy.op) has no wire spec")
            }
        }
    }

    @Test func highImpactOperationsAreLockedAndConfirmed() {
        let controls = Self.handlers[1].policies
        let quit = controls.first { $0.op == .processesQuit }
        #expect(quit?.requiresConfirmation == true && quit?.allowedWhileLocked == false)
        #expect(controls.first { $0.op == .shortcutsRun }?.allowedWhileLocked == false)
        #expect(controls.first { $0.op == .appsLaunch }?.allowedWhileLocked == false)
    }
}
