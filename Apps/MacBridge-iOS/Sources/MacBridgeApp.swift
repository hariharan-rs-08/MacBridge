import SwiftUI
import BridgeProtocol
import BridgeCore
import BridgeSecurity
import BridgeTransport
import BridgeDiscovery
import CompanionRenderer
import CompanionStore

/// Universal iPhone/iPad companion: native flows plus the renderer for
/// agent-defined widgets (ADR-020). Phase 0 only proves that every companion
/// package links.
@main
struct MacBridgeApp: App {
    var body: some Scene {
        WindowGroup {
            ContentUnavailableView(
                "No Mac paired yet",
                systemImage: "laptopcomputer.and.iphone",
                description: Text("Phase 0 skeleton. \(Self.linkedModules.count) modules linked.")
            )
        }
    }

    static let linkedModules = [
        BridgeProtocolModule.name, BridgeCoreModule.name, BridgeSecurityModule.name,
        BridgeTransportModule.name, BridgeDiscoveryModule.name,
        CompanionRendererModule.name, CompanionStoreModule.name,
    ]
}
