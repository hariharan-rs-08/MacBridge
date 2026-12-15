import AgentRuntime
import AgentServer
import AgentStore
import BridgeCore
import BridgeProtocol
import BridgeSecurity
import Foundation
import Network
import Observation

/// The Mac app's model (UX M1–M5): owns the agent's identity, its stores and
/// the server, and publishes what the menu and windows show.
@MainActor
@Observable
public final class AgentController {
    public enum Sharing: Equatable, Sendable {
        case off
        case starting
        case on(port: UInt16)
        case paused
        /// The Mac is going to sleep (4.17); sharing resumes on wake.
        case asleep
        /// Another macOS account is at the screen (4.17).
        case otherUser
        /// The Mac is on a network that isn't trusted (ADR-019): nothing listens.
        case untrustedNetwork
        /// No network with a router (offline).
        case offline
        case failed(String)
    }

    /// The pairing window (UX M3).
    public struct PairingWindow: Equatable, Sendable {
        public var link: String
        public var expiresAt: Date
        public var hosts: [String]
    }

    /// One row of the device list (UX M5).
    public struct DeviceRow: Identifiable, Equatable, Sendable {
        public var record: DeviceRecord
        public var connected: Bool
        public var id: UUID { record.id }
    }

    /// Everything the controller needs from the outside, so tests can swap it.
    public struct Dependencies: Sendable {
        public var folder: URL
        public var identityStore: any IdentityStore
        public var identityLabel: String
        public var storeKey: any StoreKeyProvider
        public var clock: any BridgeClock
        public var environment: any SessionEnvironment
        public var audit: any AuditSink
        public var agentName: String
        public var agentVersion: String
        public var port: UInt16
        public var advertise: Bool
        public var addresses: @Sendable () -> [String]
        public var hardwareUUID: @Sendable () -> String?
        public var networks: any NetworkProvider

        public init(folder: URL, identityStore: any IdentityStore, identityLabel: String, storeKey: any StoreKeyProvider,
                    clock: any BridgeClock, environment: any SessionEnvironment, audit: any AuditSink,
                    agentName: String, agentVersion: String, port: UInt16, advertise: Bool,
                    addresses: @escaping @Sendable () -> [String], hardwareUUID: @escaping @Sendable () -> String?,
                    networks: any NetworkProvider = FixedNetworkProvider(FixedNetworkProvider.home)) {
            self.networks = networks
            self.folder = folder
            self.identityStore = identityStore
            self.identityLabel = identityLabel
            self.storeKey = storeKey
            self.clock = clock
            self.environment = environment
            self.audit = audit
            self.agentName = agentName
            self.agentVersion = agentVersion
            self.port = port
            self.advertise = advertise
            self.addresses = addresses
            self.hardwareUUID = hardwareUUID
        }

        /// The real Mac: data-protection Keychain, Application Support, port 47800.
        public static func production(agentVersion: String) -> Dependencies {
            Dependencies(
                folder: AgentPaths.applicationSupport,
                identityStore: KeychainIdentityStore(keychain: .dataProtection),
                identityLabel: "com.macbridge.agent",
                storeKey: KeychainStoreKey(),
                clock: SystemClock(),
                environment: MacSessionEnvironment(),
                audit: FileAuditSink(folder: AgentPaths.applicationSupport),
                agentName: Host.current().localizedName ?? "Mac",
                agentVersion: agentVersion,
                port: 47800,
                advertise: true,
                addresses: { PairingHosts.current() },
                hardwareUUID: { HardwareID.platformUUID() },
                networks: SystemNetworkProvider()
            )
        }
    }

    public private(set) var sharing: Sharing = .off {
        didSet {
            if sharing != oldValue { Log.controller.info("sharing: \(String(describing: self.sharing), privacy: .public)") }
        }
    }
    public private(set) var devices: [DeviceRow] = []
    public private(set) var pairing: PairingWindow?
    public private(set) var pendingApprovals: [PendingApproval] = []
    /// Why the last "Pair a device" couldn't open a window.
    public private(set) var pairingProblem: String?
    /// Set when `devices.json` couldn't be used (UX: "devices need pairing again").
    public private(set) var storeProblem: String?
    /// Set when the Mac's hardware changed and a new identity was made (6.10).
    public private(set) var identityRenewed = false
    public private(set) var agentID: UUID?
    public private(set) var agentPin: SPKIPin?
    public private(set) var keyStorage: KeyStorage?
    public var holdsActivity: Bool { activity != nil }
    /// Trusted networks and the "Share on every network" switch (ADR-019, UX M7).
    public private(set) var trust: NetworkTrust?
    /// The network the Mac is on now, and its trusted entry if any.
    public private(set) var currentNetwork: ObservedNetwork?
    public var currentTrustedNetwork: TrustedNetwork? { currentNetwork.flatMap { trust?.trusted($0) } }
    public var agentName: String { dependencies.agentName }

    public let dependencies: Dependencies
    public private(set) var server: AgentServer?
    private var registry: PersistentDeviceRegistry?
    private var pairingCoordinator: PairingCoordinator?
    private var identity: DeviceIdentity?
    private var eventsTask: Task<Void, Never>?
    private var pairingTimer: Task<Void, Never>?
    /// Handlers the app registers; re-registered on every (re)start.
    private var handlers: [any OperationHandler] = []
    /// Called with each new server (e.g. the automation engine needs its router).
    public var onServerStarted: [@MainActor (AgentServer) async -> Void] = []
    /// Called when a device is removed (its automations stop, docs 6.8).
    public var onDeviceRemoved: [@MainActor (UUID) async -> Void] = []
    /// Mac events for automations ("macWoke", "networkChanged").
    public var onEvent: [@MainActor (String) async -> Void] = []
    private var environmentTask: Task<Void, Never>?
    private var networkTask: Task<Void, Never>?
    /// `grants.request` (docs 6.6); registered with every server.
    private var grantRequests: GrantRequests?
    /// Permission requests from devices waiting for the Mac user.
    public private(set) var pendingGrantRequests: [GrantRequestEvent] = []
    /// The Mac user's "allowed while locked" switches (requirements 2.4).
    public private(set) var lockedSettings: [String: Bool] = [:]
    private var settingsStore: VersionedStore<[String: Bool]>?
    private var trustStore: VersionedStore<NetworkTrust>?
    /// Held while a device is connected so App Nap doesn't slow the agent (4.17).
    private var activity: NSObjectProtocol?

    public init(dependencies: Dependencies) {
        self.dependencies = dependencies
    }

    public func register(_ handler: any OperationHandler) {
        handlers.append(handler)
    }

    // MARK: - Life cycle

    /// Loads (or creates) identity and stores, then starts sharing.
    public func start() async {
        guard sharing == .off || sharing == .paused || sharing == .untrustedNetwork || sharing == .offline || isFailed else {
            Log.controller.debug("start ignored: sharing is \(String(describing: self.sharing), privacy: .public)")
            return
        }
        Log.controller.notice("Starting sharing")
        watchEnvironment()
        watchNetworks()
        // Only the account at the screen serves devices (4.17).
        guard await dependencies.environment.isActiveConsoleUser else {
            Log.controller.notice("This account isn't at the screen; not serving devices")
            sharing = .otherUser
            return
        }
        sharing = .starting
        do {
            try prepareIdentity()
            loadTrust()
            // ADR-019: listen only on a trusted network, bound to its interface.
            currentNetwork = await dependencies.networks.current()
            guard let network = currentNetwork else {
                Log.network.notice("No network with a router; serving USB only")
                try await startUSBOnly()
                sharing = .offline
                return
            }
            guard trust?.isTrusted(network) == true else {
                Log.network.notice("Network \(self.summary(of: network), privacy: .public) isn't trusted; serving USB only")
                try await startUSBOnly()
                sharing = .untrustedNetwork
                return
            }
            let everyNetwork = trust?.shareOnEveryNetwork == true
            Log.network.info("Network \(self.summary(of: network), privacy: .public) trusted\(everyNetwork ? " (share on every network)" : "", privacy: .public)")
            let interface = everyNetwork ? nil : await dependencies.networks.interface(named: network.interfaceName)
            if !everyNetwork, interface == nil {
                Log.network.error("Interface \(network.interfaceName, privacy: .public) not found in the current path; listening on every interface")
            }
            try await startServer(on: interface)
        } catch {
            sharing = .failed(Self.describe(error))
            Log.controller.error("start failed: \(Self.describe(error), privacy: .public)")
        }
    }

    /// UX M2 "Pause sharing": every device gets `goodbye(paused)`.
    public func pause() async {
        guard case .on = sharing else { return }
        Log.controller.notice("Pausing sharing")
        await stopServer(.paused)
        sharing = .paused
    }

    public func resume() async {
        guard sharing == .paused else { return }
        Log.controller.notice("Resuming sharing")
        await start()
    }

    /// Quit: devices are told the Mac is going away for a moment.
    public func shutDown() async {
        Log.controller.notice("Shutting down")
        environmentTask?.cancel()
        environmentTask = nil
        networkTask?.cancel()
        networkTask = nil
        await stopServer(.restarting)
        sharing = .off
    }

    // MARK: - Trusted networks (ADR-019, UX M2/M7)

    private func loadTrust() {
        guard trust == nil else { return }
        let store = VersionedStore<NetworkTrust>(name: "networks", folder: dependencies.folder, schemaVersion: 1,
                                                 signer: dependencies.storeKey)
        trustStore = store
        do {
            trust = try store.load()?.value ?? .fresh()
            Log.network.info("Loaded \(self.trust?.networks.count ?? 0, privacy: .public) trusted networks; share on every network: \(self.trust?.shareOnEveryNetwork ?? false, privacy: .public)")
        } catch {
            // An edited networks.json is refused (moved to Quarantine): start
            // with no trusted networks rather than trusting what it said.
            trust = .fresh()
            Log.network.error("Trusted networks couldn't be loaded (\(String(describing: error), privacy: .public)); starting with none")
        }
    }

    private func saveTrust() {
        guard let trust, let store = trustStore else { return }
        let revision = ((try? store.load())?.revision ?? 0) + 1
        do {
            try store.save(trust, revision: revision)
        } catch {
            Log.network.error("Saving trusted networks failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Interface, type, router readability and a short fingerprint prefix;
    /// never the router's hardware address.
    private func summary(of network: ObservedNetwork) -> String {
        let fingerprint = trust.map { String(network.fingerprint(salt: $0.salt).prefix(8)) } ?? "?"
        return "\(network.interfaceName) \(network.interfaceType) \(network.subnet), router \(network.certain ? "read" : "unreadable"), fp \(fingerprint)"
    }

    /// UX M2 "Share on this network" (also done by pairing, ADR-019).
    public func trustCurrentNetwork() async {
        loadTrust()
        if currentNetwork == nil { currentNetwork = await dependencies.networks.current() }
        guard let network = currentNetwork else {
            Log.network.error("Can't trust the current network: the Mac isn't on one")
            return
        }
        trust?.trust(network)
        Log.network.notice("Trusted network \(self.summary(of: network), privacy: .public)")
        saveTrust()
        if sharing == .untrustedNetwork { await start() }
    }

    public func removeTrustedNetwork(_ fingerprint: String) async {
        Log.network.notice("Removing trusted network fp \(fingerprint.prefix(8), privacy: .public)")
        trust?.remove(fingerprint)
        saveTrust()
        await networkChanged()
    }

    public func renameTrustedNetwork(_ fingerprint: String, to label: String) {
        Log.network.info("Renaming trusted network fp \(fingerprint.prefix(8), privacy: .public) to \(label)")
        trust?.rename(fingerprint, to: label)
        saveTrust()
    }

    public func setShareOnEveryNetwork(_ on: Bool) async {
        Log.network.notice("Share on every network: \(on, privacy: .public)")
        trust?.shareOnEveryNetwork = on
        saveTrust()
        await networkChanged()
    }

    private func watchNetworks() {
        guard networkTask == nil else { return }
        let changes = dependencies.networks.changes
        networkTask = Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                await self.networkChanged()
            }
        }
    }

    /// A path change: serve, or stop, according to the new network's trust.
    /// The loopback port USB pipes are spliced into (ADR-016).
    public var usbBridgePort: UInt16? { server?.loopbackPort }

    /// A paired device's `usbLinkKey` (ADR-013), nil when unknown or revoked.
    public func usbLinkKey(for deviceID: UUID) async -> Data? {
        guard let record = await registry?.device(id: deviceID), !record.revoked, record.usbLinkKey.count == 32 else { return nil }
        return record.usbLinkKey
    }

    public func networkChanged() async {
        for hook in onEvent { await hook("networkChanged") }
        switch sharing {
        case .on, .untrustedNetwork, .offline, .failed:
            let previous = currentNetwork
            let now = await dependencies.networks.current()
            let stillTrusted = now.map { trust?.isTrusted($0) == true } ?? false
            if case .on = sharing, now == previous, stillTrusted {
                Log.network.debug("Network path changed; same trusted network, listener kept")
                return
            }
            Log.network.notice("Network changed: \(previous.map { self.summary(of: $0) } ?? "none", privacy: .public) -> \(now.map { self.summary(of: $0) } ?? "none", privacy: .public), trusted \(stillTrusted, privacy: .public); restarting sharing")
            if server != nil { await stopServer(.restarting) }
            sharing = .off
            await start()
        default:
            Log.network.debug("Network changed while sharing is \(String(describing: self.sharing), privacy: .public); ignored")
            return    // paused, asleep, another user: their own events restart sharing
        }
    }

    // MARK: - Session environment (4.17)

    private func watchEnvironment() {
        guard environmentTask == nil else { return }
        let events = dependencies.environment.events
        environmentTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                await self.environmentChanged(event)
            }
        }
    }

    public func environmentChanged(_ event: EnvironmentEvent) async {
        switch event {
        case .screenLocked, .screenUnlocked:
            Log.controller.debug("Session event: \(String(describing: event), privacy: .public)")
        default:
            Log.controller.notice("Session event: \(String(describing: event), privacy: .public) (sharing \(String(describing: self.sharing), privacy: .public))")
        }
        switch event {
        case .willSleep:
            guard case .on = sharing else { return }
            await stopServer(.sleeping)
            sharing = .asleep
        case .didWake:
            for hook in onEvent { await hook("macWoke") }
            guard sharing == .asleep else { return }
            sharing = .off
            await start()
        case .userSwitchedOut:
            guard case .on = sharing else { return }
            await stopServer(.userSwitched)
            sharing = .otherUser
        case .userSwitchedIn:
            guard sharing == .otherUser else { return }
            sharing = .off
            await start()
        case .screenLocked, .screenUnlocked:
            break   // the router asks for the lock state on each request
        }
    }

    private var isFailed: Bool { if case .failed = sharing { true } else { false } }

    private func prepareIdentity() throws {
        if identity != nil { return }
        let store = VersionedStore<AgentRecord>(name: "agent", folder: dependencies.folder, schemaVersion: 1)
        let currentHardware = dependencies.hardwareUUID()
        if currentHardware == nil { Log.identity.error("Hardware UUID unavailable; hardware binding can't be checked") }
        var record: AgentRecord?
        do {
            record = try store.load()?.value
        } catch {
            Log.identity.error("agent.json couldn't be loaded: \(String(describing: error), privacy: .public)")
        }
        var existing = try dependencies.identityStore.load(label: dependencies.identityLabel)

        // 6.10: a different Mac (restored backup, Migration Assistant) gets a
        // new identity, and its paired devices must pair again.
        if let saved = record?.hardwareUUID, let currentHardware, saved != currentHardware {
            Log.identity.notice("Hardware changed since the identity was made; renewing it, paired devices must pair again")
            dependencies.identityStore.delete(label: dependencies.identityLabel)
            existing = nil
            record = nil
            identityRenewed = true
            do {
                try FileManager.default.removeItem(at: dependencies.folder.appendingPathComponent("devices.json"))
            } catch CocoaError.fileNoSuchFile {
                // nothing to remove
            } catch {
                Log.identity.error("Removing the old device list failed: \(String(describing: error), privacy: .public)")
            }
        }
        if record == nil || existing == nil {
            if existing == nil {
                existing = try dependencies.identityStore.create(label: dependencies.identityLabel,
                                                                 commonName: "MacBridge \(dependencies.agentName)",
                                                                 preferSecureEnclave: true)
            }
            record = AgentRecord(agentID: record?.agentID ?? UUID(), hardwareUUID: currentHardware)
            do {
                try store.save(record!, revision: 1)
            } catch {
                Log.identity.error("Saving agent.json failed: \(String(describing: error), privacy: .public)")
            }
        }
        Log.identity.info("Agent \(record!.agentID.uuidString, privacy: .public) ready, key in \(existing!.storage.rawValue, privacy: .public)")
        identity = existing
        agentID = record!.agentID
        agentPin = existing!.pin
        keyStorage = existing!.storage
    }

    /// USB is never affected by network trust (ADR-019, docs 7.4): with no
    /// trusted network the server runs with only its loopback listener.
    private func startUSBOnly() async throws {
        try await startServer(on: nil, network: false)
    }

    private func startServer(on interface: NWInterface?, network: Bool = true) async throws {
        Log.controller.info("Starting server: \(network ? "network + loopback" : "loopback only", privacy: .public), interface \(interface?.name ?? "any", privacy: .public)")
        // A USB-only server (untrusted network) is replaced by a full one.
        if let old = server {
            eventsTask?.cancel()
            eventsTask = nil
            await old.stop(.restarting)
            server = nil
        }
        guard let identity, let agentID else {
            Log.controller.fault("startServer called without an identity")
            return
        }
        if registry == nil {
            let registry = PersistentDeviceRegistry(folder: dependencies.folder, key: dependencies.storeKey)
            self.registry = registry
            if let problem = await registry.loadProblem {
                storeProblem = Self.describe(problem)
                Log.devices.error("Device list problem shown to the user: \(String(describing: problem), privacy: .public)")
            }
        }
        let registry = self.registry!
        let coordinator = PairingCoordinator(agentID: agentID, agentPin: identity.pin, registry: registry,
                                             clock: dependencies.clock) { [weak self] approval in
            Task { @MainActor in self?.approvalArrived(approval) }
        }
        pairingCoordinator = coordinator
        var configuration = AgentConfiguration(agentID: agentID, agentName: dependencies.agentName,
                                               agentVersion: dependencies.agentVersion)
        configuration.port = dependencies.port
        configuration.advertise = dependencies.advertise
        configuration.requiredInterface = interface
        let server = AgentServer(configuration: configuration, identity: identity.identity, registry: registry,
                                 pairing: coordinator, clock: dependencies.clock, audit: dependencies.audit,
                                 environment: dependencies.environment)
        for handler in handlers { await server.router.register(handler) }
        if grantRequests == nil {
            grantRequests = GrantRequests(clock: dependencies.clock) { [weak self] event in
                Task { @MainActor in self?.pendingGrantRequests.append(event) }
            }
        }
        await server.router.register(grantRequests!)
        loadLockedSettings()
        for (permission, allowed) in lockedSettings {
            await server.router.setAllowedWhileLocked(allowed, forPermission: PermissionID(rawValue: permission))
        }
        let port = network ? try await server.start() : 0
        let loopbackPort = try await server.startLoopback()
        Log.controller.notice("Server up: \(network ? "port \(port)" : "no network listener", privacy: .public), loopback port \(loopbackPort, privacy: .public), instance \(server.instanceID.uuidString, privacy: .public)")
        self.server = server
        for hook in onServerStarted { await hook(server) }
        if network { sharing = .on(port: port) }
        eventsTask = Task { [weak self] in
            for await _ in server.events { await self?.refreshDevices() }
        }
        await refreshDevices()
    }

    private func stopServer(_ reason: GoodbyeReason) async {
        Log.controller.info("Stopping server (\(reason.rawValue, privacy: .public))")
        cancelPairing()
        pendingApprovals = []
        eventsTask?.cancel()
        eventsTask = nil
        await server?.stop(reason)
        server = nil
        await refreshDevices()
    }

    // MARK: - Pairing (UX M3, M4)

    /// Opens a pairing window with a fresh one-time code. Returns the link
    /// the QR code shows.
    @discardableResult
    public func beginPairing() async -> PairingWindow? {
        // ADR-019: pairing a device trusts the network the Mac is on.
        if sharing == .untrustedNetwork { await trustCurrentNetwork() }
        guard case let .on(port) = sharing, let coordinator = pairingCoordinator, let agentID, let agentPin else {
            Log.pairing.error("Can't open a pairing window: sharing is \(String(describing: self.sharing), privacy: .public)")
            return nil
        }
        let hosts = dependencies.addresses()
        guard !hosts.isEmpty else {
            Log.pairing.error("Can't open a pairing window: no usable local address")
            pairingProblem = "This Mac isn't on a local network. Connect to Wi-Fi or Ethernet and try again."
            return nil
        }
        pairingProblem = nil
        let code = await coordinator.open()
        let payload = PairingPayload(macName: dependencies.agentName, agentID: agentID, agentPin: agentPin,
                                     hosts: hosts, port: port, code: code)
        let lifetime = await coordinator.codeLifetime
        let window = PairingWindow(link: payload.url.absoluteString, expiresAt: Date().addingTimeInterval(lifetime), hosts: hosts)
        pairing = window
        Log.pairing.notice("Pairing link ready: hosts [\(hosts.joined(separator: ", "), privacy: .public)], port \(port, privacy: .public), expires in \(Int(lifetime), privacy: .public) s")
        pairingTimer?.cancel()
        pairingTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(lifetime))
            guard !Task.isCancelled else { return }
            self?.pairingExpired()
        }
        return window
    }

    // MARK: - Pairing over the USB cable (docs 7.4)

    /// Which Mac this is, for an unpaired iPhone on the cable; nil while the
    /// agent isn't serving (paused, asleep, another user at the screen).
    public func usbPairingIdentity() -> (agentID: UUID, name: String)? {
        guard server != nil, pairingCoordinator != nil, let agentID else { return nil }
        return (agentID, dependencies.agentName)
    }

    /// The iPhone on the cable asked to pair: the link it gets instead of a
    /// QR code. Reuses the code of a pairing window that's already open.
    /// Unlike the QR flow this doesn't trust the current network (ADR-019):
    /// the cable says nothing about it.
    public func usbPairingOffer() async -> String? {
        guard server != nil, let coordinator = pairingCoordinator, let agentID, let agentPin else {
            Log.pairing.error("USB pairing offer refused: the agent isn't serving")
            return nil
        }
        let code: PairingCode
        if let window = pairing, await coordinator.isOpen, let open = try? PairingPayload.parse(window.link) {
            code = open.code
            Log.pairing.info("USB pairing offer: using the open pairing window's code")
        } else {
            code = await coordinator.open()
            Log.pairing.notice("USB pairing offer: opened a pairing window for the iPhone on the cable")
        }
        let port: UInt16
        let hosts: [String]
        if case let .on(listening) = sharing {
            port = listening
            hosts = dependencies.addresses()
        } else {
            port = dependencies.port      // Wi-Fi works once the network is trusted
            hosts = []
        }
        let payload = PairingPayload(macName: dependencies.agentName, agentID: agentID, agentPin: agentPin,
                                     hosts: hosts, port: port, code: code)
        return payload.usbOfferLink
    }

    public func cancelPairing() {
        if pairing != nil { Log.pairing.info("Pairing window cancelled") }
        pairingTimer?.cancel()
        pairingTimer = nil
        pairing = nil
        if let coordinator = pairingCoordinator { Task { await coordinator.close() } }
    }

    private func pairingExpired() {
        Log.pairing.notice("Pairing window expired")
        pairing = nil
    }

    private func approvalArrived(_ approval: PendingApproval) {
        Log.pairing.notice("Approval \(approval.id.uuidString, privacy: .public) waiting for the Mac user")
        pendingApprovals.append(approval)
        // The code was used: the QR code is no longer valid.
        pairingTimer?.cancel()
        pairing = nil
    }

    public func approve(_ id: UUID) async {
        let approval = pendingApprovals.first { $0.id == id }
        pendingApprovals.removeAll { $0.id == id }
        let approved = await pairingCoordinator?.approve(id) ?? false
        if approved {
            Log.pairing.notice("Mac user approved \(id.uuidString, privacy: .public)")
        } else {
            Log.pairing.error("Approving \(id.uuidString, privacy: .public) failed: claim gone (timed out or server restarted) or key generation failed")
        }
        await audit("pairing.approve", outcome: approved ? "ok" : "failed", detail: approval.map { "\($0.platform) \($0.model)" })
        await refreshDevices()
    }

    public func reject(_ id: UUID) async {
        pendingApprovals.removeAll { $0.id == id }
        let rejected = await pairingCoordinator?.reject(id) ?? false
        Log.pairing.notice("Mac user rejected \(id.uuidString, privacy: .public)\(rejected ? "" : " (no pending claim)", privacy: .public)")
        await audit("pairing.approve", outcome: "rejected")
    }

    /// Records a Mac-side action in the audit log (FR-14).
    private func audit(_ op: String, outcome: String, detail: String? = nil) async {
        await dependencies.audit.record(AuditEntry(time: Date(), principal: "local", op: OperationID(rawValue: op),
                                                   outcome: outcome, detail: detail))
    }

    /// The audit log, newest first (Mac app viewer).
    public func auditEntries() -> [AuditEntry] {
        (dependencies.audit as? FileAuditSink)?.entries() ?? []
    }

    /// An automation owner's current grants (docs 6.8): the Mac user has
    /// everything; a device has its grants unless removed or revoked.
    public func grants(ofOwner owner: String) async -> Set<PermissionID>? {
        if owner == "local" { return nil }
        guard let id = UUID(uuidString: owner), let record = await registry?.device(id: id), !record.revoked else { return nil }
        return Set(record.grants)
    }

    // MARK: - Grant requests (docs 6.6)

    public func answer(_ request: GrantRequestEvent, allow: Bool) async {
        pendingGrantRequests.removeAll { $0.id == request.id }
        guard let event = await grantRequests?.take(request.id) else {   // expired
            Log.devices.info("Grant request \(request.id.uuidString, privacy: .public) answered after it expired")
            return
        }
        Log.devices.notice("Grant request \(event.id.uuidString, privacy: .public): \(event.permission.rawValue, privacy: .public) \(allow ? "allowed" : "denied", privacy: .public) for device \(event.deviceID.uuidString, privacy: .public)")
        if allow { await setGrant(event.permission, true, for: event.deviceID) }
        await audit("grants.request", outcome: allow ? "allowed" : "denied", detail: event.permission.rawValue)
    }

    // MARK: - Allowed while locked (requirements 2.4)

    public static let lockedDefaults: [PermissionID: Bool] = [
        .metricsRead: true, .processesRead: true, .mediaControl: true, .developerStatusRead: true,
        .applicationsLaunch: false, .shortcutsExecute: false, .processesSignal: false, .developerControl: false,
    ]

    public func allowedWhileLocked(_ permission: PermissionID) -> Bool {
        lockedSettings[permission.rawValue] ?? Self.lockedDefaults[permission] ?? false
    }

    public func setAllowedWhileLocked(_ permission: PermissionID, _ allowed: Bool) async {
        loadLockedSettings()
        lockedSettings[permission.rawValue] = allowed
        Log.controller.notice("Allowed while locked: \(permission.rawValue, privacy: .public) = \(allowed, privacy: .public)")
        do {
            try settingsStore?.save(lockedSettings, revision: Int(Date().timeIntervalSince1970))
        } catch {
            Log.controller.error("Saving locked-screen settings failed: \(String(describing: error), privacy: .public)")
        }
        await server?.router.setAllowedWhileLocked(allowed, forPermission: permission)
        await audit("settings.allowedWhileLocked", outcome: allowed ? "on" : "off", detail: permission.rawValue)
    }

    private func loadLockedSettings() {
        guard settingsStore == nil else { return }
        let store = VersionedStore<[String: Bool]>(name: "locked", folder: dependencies.folder, schemaVersion: 1, signer: dependencies.storeKey)
        settingsStore = store
        do {
            lockedSettings = try store.load()?.value ?? [:]
        } catch {
            lockedSettings = [:]
            Log.controller.error("Locked-screen settings couldn't be loaded (\(String(describing: error), privacy: .public)); using defaults")
        }
    }

    // MARK: - Devices (UX M5)

    public func refreshDevices() async {
        guard let registry else { devices = []; return }
        let connected = await server?.connectedDeviceIDs() ?? []
        devices = await registry.all().filter { !$0.revoked }.map { DeviceRow(record: $0, connected: connected.contains($0.id)) }
        Log.devices.debug("\(self.devices.count, privacy: .public) devices, \(connected.count, privacy: .public) connected")
        if connected.isEmpty, let token = activity {
            ProcessInfo.processInfo.endActivity(token)
            activity = nil
            Log.controller.info("No device connected; App Nap activity ended")
        } else if !connected.isEmpty, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                             reason: "Serving connected devices")
            Log.controller.info("Device connected; holding an App Nap activity")
        }
    }

    /// "Remove…": disconnects the device at once and forgets it.
    public func remove(_ id: UUID) async {
        Log.devices.notice("Removing device \(id.uuidString, privacy: .public)")
        let record = await registry?.device(id: id)
        if let server { await server.revoke(id) } else { await registry?.revoke(id) }
        await registry?.remove(id)
        await audit("device.remove", outcome: "ok", detail: record.map { "\($0.platform) \($0.model)" })
        for hook in onDeviceRemoved { await hook(id) }
        await refreshDevices()
    }

    public func setGrant(_ permission: PermissionID, _ granted: Bool, for id: UUID) async {
        guard let registry, let record = await registry.device(id: id) else {
            Log.devices.error("Grant change for unknown device \(id.uuidString, privacy: .public)")
            return
        }
        Log.devices.notice("\(granted ? "Granting" : "Removing", privacy: .public) \(permission.rawValue, privacy: .public) for device \(id.uuidString, privacy: .public)")
        var grants = record.grants.filter { $0 != permission }
        if granted { grants.append(permission) }
        await registry.setGrants(grants.sorted { $0.rawValue < $1.rawValue }, for: id)
        await audit("grants.change", outcome: granted ? "granted" : "removed", detail: permission.rawValue)
        await server?.refreshSessions(for: id)
        await refreshDevices()
    }

    /// The user chose "Pair again" after a store problem.
    public func startFreshDeviceList() async {
        Log.devices.notice("User chose to start a fresh device list")
        await registry?.startFresh()
        storeProblem = nil
        await refreshDevices()
    }

    public func acknowledgeIdentityRenewal() { identityRenewed = false }

    static func describe(_ error: any Error) -> String {
        switch error {
        case let error as StoreLoadProblem:
            switch error {
            case .signatureInvalid: "The device list was changed outside MacBridge, so it can't be trusted."
            case .unreadable: "The device list is damaged."
            case .newerSchema: "The device list was saved by a newer version of MacBridge."
            case .migrationFailed: "The device list couldn't be updated to this version."
            case .key: "The key that protects the device list isn't available."
            }
        case let error as NWErrorDescription: error.text
        default: String(describing: error)
        }
    }
}

/// Lets tests and the app turn Network errors into a sentence.
struct NWErrorDescription: Error { let text: String }
