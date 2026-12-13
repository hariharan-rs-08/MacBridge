import AgentHost
import AgentMonitoring
import AppKit
import Foundation

/// `MacBridge --self-check <file>`: starts the agent without Bonjour, writes
/// what it found as JSON, and quits. It changes no settings. Used by the build checks and in bug
/// reports; it opens no windows.
@MainActor
enum SelfCheck {
    static func run(writingTo path: String) async {
        var dependencies = AgentController.Dependencies.production(agentVersion: AppDelegate.version)
        dependencies.advertise = false
        dependencies.port = 0
        let controller = AgentController(dependencies: dependencies)
        await controller.start()
        var report: [String: String] = [
            "version": AppDelegate.version,
            "sharing": "\(controller.sharing)",
            "keyStorage": controller.keyStorage?.rawValue ?? "none",
            "agentPinPrefix": String(controller.agentPin?.rawValue.prefix(8) ?? ""),
            "devices": "\(controller.devices.count)",
            "storeProblem": controller.storeProblem ?? "none",
            "identityRenewed": "\(controller.identityRenewed)",
            "network": controller.currentNetwork.map { "\($0.interfaceName) \($0.interfaceType), router \($0.certain ? "read" : "unreadable")" } ?? "none",
            "networkTrusted": "\(controller.currentTrustedNetwork != nil)",
        ]
        report["footprintMB"] = "\(ProcessCost.footprint >> 20)"
        // Read-only: no pairing window (pairing would trust the network).
        report["pairingHosts"] = "\(dependencies.addresses().count)"
        await controller.shutDown()
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
        NSApp.terminate(nil)
    }
}
