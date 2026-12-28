import AgentServer
import BridgeCore
import BridgeSecurity
import Foundation
import Observation

/// Pairing as the Mac user sees it (UX M3, M4): the window with a one-time
/// code, the same over the USB cable, and the devices waiting for an answer.
@MainActor
@Observable
final class PairingDesk {
    private(set) var window: AgentController.PairingWindow?
    private(set) var approvals: [PendingApproval] = []
    /// Why the last "Pair a device" couldn't open a window.
    private(set) var problem: String?

    @ObservationIgnored private let macName: String
    @ObservationIgnored private var coordinator: PairingCoordinator?
    @ObservationIgnored private var identity: (agentID: UUID, pin: SPKIPin)?
    @ObservationIgnored private var timer: Task<Void, Never>?

    init(macName: String) { self.macName = macName }

    /// A new server: codes are claimed through the coordinator this returns.
    func serverStarting(agentID: UUID, pin: SPKIPin, registry: PersistentDeviceRegistry, clock: any BridgeClock) -> PairingCoordinator {
        let coordinator = PairingCoordinator(agentID: agentID, agentPin: pin, registry: registry, clock: clock) { [weak self] approval in
            Task { @MainActor in self?.arrived(approval) }
        }
        self.coordinator = coordinator
        identity = (agentID, pin)
        return coordinator
    }

    func serverStopping() {
        cancel()
        approvals = []
    }

    /// Opens a window with a fresh one-time code.
    func open(hosts: [String], port: UInt16) async -> AgentController.PairingWindow? {
        guard let coordinator, let identity else {
            Log.pairing.error("Can't open a pairing window: no server yet")
            return nil
        }
        guard !hosts.isEmpty else {
            Log.pairing.error("Can't open a pairing window: no usable local address")
            problem = String(localized: "This Mac isn’t on a local network. Connect to Wi-Fi or Ethernet and try again.", bundle: .module)
            return nil
        }
        problem = nil
        let code = await coordinator.open()
        let payload = PairingPayload(macName: macName, agentID: identity.agentID, agentPin: identity.pin, hosts: hosts, port: port, code: code)
        let lifetime = await coordinator.codeLifetime
        let window = AgentController.PairingWindow(link: payload.url.absoluteString, expiresAt: Date().addingTimeInterval(lifetime), hosts: hosts)
        self.window = window
        Log.pairing.notice("Pairing link ready: hosts [\(hosts.joined(separator: ", "), privacy: .public)], port \(port, privacy: .public), expires in \(Int(lifetime), privacy: .public) s")
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(lifetime))
            guard !Task.isCancelled else { return }
            self?.expired()
        }
        return window
    }

    /// The link for the iPhone on the cable (docs 7.4). Reuses the code of a
    /// window that's already open.
    func usbOffer(hosts: [String], port: UInt16) async -> String? {
        guard let coordinator, let identity else { return nil }
        let code: PairingCode
        if let window, await coordinator.isOpen, let open = try? PairingPayload.parse(window.link) {
            code = open.code
            Log.pairing.info("USB pairing offer: using the open pairing window's code")
        } else {
            code = await coordinator.open()
            Log.pairing.notice("USB pairing offer: opened a pairing window for the iPhone on the cable")
        }
        return PairingPayload(macName: macName, agentID: identity.agentID, agentPin: identity.pin, hosts: hosts, port: port, code: code).usbOfferLink
    }

    func cancel() {
        if window != nil { Log.pairing.info("Pairing window cancelled") }
        timer?.cancel()
        timer = nil
        window = nil
        if let coordinator { Task { await coordinator.close() } }
    }

    private func expired() {
        Log.pairing.notice("Pairing window expired")
        window = nil
    }

    private func arrived(_ approval: PendingApproval) {
        Log.pairing.notice("Approval \(approval.id.uuidString, privacy: .public) waiting for the Mac user")
        approvals.append(approval)
        // The code was used: the QR code is no longer valid.
        timer?.cancel()
        window = nil
    }

    /// The Mac user allowed the device; false when the claim is gone.
    func approve(_ id: UUID) async -> (approved: Bool, approval: PendingApproval?) {
        let approval = approvals.first { $0.id == id }
        approvals.removeAll { $0.id == id }
        let approved = await coordinator?.approve(id) ?? false
        if approved {
            Log.pairing.notice("Mac user approved \(id.uuidString, privacy: .public)")
        } else {
            Log.pairing.error("Approving \(id.uuidString, privacy: .public) failed: claim gone (timed out or server restarted) or key generation failed")
        }
        return (approved, approval)
    }

    func reject(_ id: UUID) async {
        approvals.removeAll { $0.id == id }
        let rejected = await coordinator?.reject(id) ?? false
        Log.pairing.notice("Mac user rejected \(id.uuidString, privacy: .public)\(rejected ? "" : " (no pending claim)", privacy: .public)")
    }
}
