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
        let summary = ["sharing", "keyStorage", "devices", "storeProblem", "networkTrusted", "footprintMB", "pairingHosts"]
            .map { "\($0)=\(report[$0] ?? "?")" }.joined(separator: " ")
        Log.app.notice("Self-check result: \(summary, privacy: .public)")
        await controller.shutDown()
        do {
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: URL(fileURLWithPath: path))
            Log.app.info("Self-check report written to \(path)")
        } catch {
            Log.app.error("Self-check report couldn't be written to \(path): \(String(describing: error), privacy: .public)")
        }
        NSApp.terminate(nil)
    }
}
