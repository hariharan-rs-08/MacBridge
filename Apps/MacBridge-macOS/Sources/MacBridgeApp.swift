import SwiftUI
import AgentServer
import AgentMonitoring
import AgentCapabilities
import AgentAutomation
import AgentUSB
import AgentCatalog
import AgentStore
import AgentRuntime

/// Menu-bar app hosting the agent (ADR-015).
///
/// This target is the composition root (docs 3.4): in Phase 1 it creates the
/// feature handlers and registers them with the router. Phase 0 only proves
/// that every agent package links.
@main
struct MacBridgeApp: App {
    var body: some Scene {
        MenuBarExtra("MacBridge", systemImage: "laptopcomputer.and.iphone") {
            Text("MacBridge \(Self.linkedModules.count) modules linked")
            Divider()
            Button("Quit MacBridge") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }

    static let linkedModules = [
        AgentServerModule.name, AgentMonitoringModule.name, AgentCapabilitiesModule.name,
        AgentAutomationModule.name, AgentUSBModule.name, AgentCatalogModule.name,
        AgentStoreModule.name, AgentRuntimeModule.name,
    ]
}
