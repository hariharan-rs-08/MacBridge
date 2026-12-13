import AgentRuntime
import AgentServer
import AgentStore
import BridgeCore
import BridgeProtocol
import BridgeSecurity
import Foundation
import Network
import Observation
import os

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
                addresses: { LocalAddresses.current().map(\.address) },
                hardwareUUID: { HardwareID.platformUUID() },
                networks: SystemNetworkProvider()
            )
        }
    }

    public private(set) var sharing: Sharing = .off {
        didSet {
            if sharing != oldValue { log.info("sharing: \(String(describing: self.sharing), privacy: .public)") }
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
    private let log = Logger(subsystem: "com.macbridge.agent", category: "controller")

    public init(dependencies: Dependencies) {
        self.dependencies = dependencies
    }

    public func register(_ handler: any OperationHandler) {
        handlers.append(handler)
    }

    // MARK: - Life cycle

    /// Loads (or creates) identity and stores, then starts sharing.
    public func start() async {
        guard sharing == .off || sharing == .paused || sharing == .untrustedNetwork || sharing == .offline || isFailed else { return }
        watchEnvironment()
        watchNetworks()
        // Only the account at the screen serves devices (4.17).
        guard await dependencies.environment.isActiveConsoleUser else {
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
                try await startUSBOnly()
                sharing = .offline
                return
            }
            guard trust?.isTrusted(network) == true else {
                try await startUSBOnly()
                sharing = .untrustedNetwork
                return
            }
            let interface = trust?.shareOnEveryNetwork == true ? nil : await dependencies.networks.interface(named: network.interfaceName)
            try await startServer(on: interface)
        } catch {
            sharing = .failed(Self.describe(error))
            log.error("start failed: \(Self.describe(error), privacy: .public)")
        }
    }

    /// UX M2 "Pause sharing": every device gets `goodbye(paused)`.
    public func pause() async {
        guard case .on = sharing else { return }
        await stopServer(.paused)
        sharing = .paused
    }

    public func resume() async {
        guard sharing == .paused else { return }
        await start()
    }

    /// Quit: devices are told the Mac is going away for a moment.
    public func shutDown() async {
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
        } catch {
            // An edited networks.json is refused (moved to Quarantine): start
            // with no trusted networks rather than trusting what it said.
            trust = .fresh()
        }
    }

    private func saveTrust() {
        guard let trust, let store = trustStore else { return }
        let revision = ((try? store.load())?.revision ?? 0) + 1
        try? store.save(trust, revision: revision)
    }

    /// UX M2 "Share on this network" (also done by pairing, ADR-019).
    public func trustCurrentNetwork() async {
        loadTrust()
        if currentNetwork == nil { currentNetwork = await dependencies.networks.current() }
        guard let network = currentNetwork else { return }
        trust?.trust(network)
        saveTrust()
        if sharing == .untrustedNetwork { await start() }
    }

    public func removeTrustedNetwork(_ fingerprint: String) async {
        trust?.remove(fingerprint)
        saveTrust()
        await networkChanged()
    }

    public func renameTrustedNetwork(_ fingerprint: String, to label: String) {
        trust?.rename(fingerprint, to: label)
        saveTrust()
    }

    public func setShareOnEveryNetwork(_ on: Bool) async {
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
            if case .on = sharing, now == previous, stillTrusted { return }
            if server != nil { await stopServer(.restarting) }
            sharing = .off
            await start()
        default:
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
        var record = (try? store.load())?.value
        var existing = try dependencies.identityStore.load(label: dependencies.identityLabel)

        // 6.10: a different Mac (restored backup, Migration Assistant) gets a
        // new identity, and its paired devices must pair again.
        if let saved = record?.hardwareUUID, let currentHardware, saved != currentHardware {
            dependencies.identityStore.delete(label: dependencies.identityLabel)
            existing = nil
            record = nil
            identityRenewed = true
            try? FileManager.default.removeItem(at: dependencies.folder.appendingPathComponent("devices.json"))
        }
        if record == nil || existing == nil {
            if existing == nil {
                existing = try dependencies.identityStore.create(label: dependencies.identityLabel,
                                                                 commonName: "MacBridge \(dependencies.agentName)",
                                                                 preferSecureEnclave: true)
            }
            record = AgentRecord(agentID: record?.agentID ?? UUID(), hardwareUUID: currentHardware)
            try? store.save(record!, revision: 1)
        }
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
        // A USB-only server (untrusted network) is replaced by a full one.
        if let old = server {
            eventsTask?.cancel()
            eventsTask = nil
            await old.stop(.restarting)
            server = nil
        }
        guard let identity, let agentID else { return }
        if registry == nil {
            let registry = PersistentDeviceRegistry(folder: dependencies.folder, key: dependencies.storeKey)
            self.registry = registry
            if let problem = await registry.loadProblem { storeProblem = Self.describe(problem) }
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
        try await server.startLoopback()
        self.server = server
        for hook in onServerStarted { await hook(server) }
        if network { sharing = .on(port: port) }
        eventsTask = Task { [weak self] in
            for await _ in server.events { await self?.refreshDevices() }
        }
        await refreshDevices()
    }

    private func stopServer(_ reason: GoodbyeReason) async {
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
        guard case let .on(port) = sharing, let coordinator = pairingCoordinator, let agentID, let agentPin else { return nil }
        let hosts = dependencies.addresses()
        guard !hosts.isEmpty else {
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
        pairingTimer?.cancel()
        pairingTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(lifetime))
            guard !Task.isCancelled else { return }
            self?.pairingExpired()
        }
        return window
    }

    public func cancelPairing() {
        pairingTimer?.cancel()
        pairingTimer = nil
        pairing = nil
        if let coordinator = pairingCoordinator { Task { await coordinator.close() } }
    }

    private func pairingExpired() {
        pairing = nil
    }

    private func approvalArrived(_ approval: PendingApproval) {
        pendingApprovals.append(approval)
        // The code was used: the QR code is no longer valid.
        pairingTimer?.cancel()
        pairing = nil
    }

    public func approve(_ id: UUID) async {
        let approval = pendingApprovals.first { $0.id == id }
        pendingApprovals.removeAll { $0.id == id }
        _ = await pairingCoordinator?.approve(id)
        await audit("pairing.approve", outcome: "ok", detail: approval.map { "\($0.platform) \($0.model)" })
        await refreshDevices()
    }

    public func reject(_ id: UUID) async {
        pendingApprovals.removeAll { $0.id == id }
        _ = await pairingCoordinator?.reject(id)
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
        guard let event = await grantRequests?.take(request.id) else { return }   // expired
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
        try? settingsStore?.save(lockedSettings, revision: Int(Date().timeIntervalSince1970))
        await server?.router.setAllowedWhileLocked(allowed, forPermission: permission)
        await audit("settings.allowedWhileLocked", outcome: allowed ? "on" : "off", detail: permission.rawValue)
    }

    private func loadLockedSettings() {
        guard settingsStore == nil else { return }
        let store = VersionedStore<[String: Bool]>(name: "locked", folder: dependencies.folder, schemaVersion: 1, signer: dependencies.storeKey)
        settingsStore = store
        lockedSettings = (try? store.load()?.value) ?? [:]
    }

    // MARK: - Devices (UX M5)

    public func refreshDevices() async {
        guard let registry else { devices = []; return }
        let connected = await server?.connectedDeviceIDs() ?? []
        devices = await registry.all().filter { !$0.revoked }.map { DeviceRow(record: $0, connected: connected.contains($0.id)) }
        if connected.isEmpty, let token = activity {
            ProcessInfo.processInfo.endActivity(token)
            activity = nil
        } else if !connected.isEmpty, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                             reason: "Serving connected devices")
        }
    }

    /// "Remove…": disconnects the device at once and forgets it.
    public func remove(_ id: UUID) async {
        let record = await registry?.device(id: id)
        if let server { await server.revoke(id) } else { await registry?.revoke(id) }
        await registry?.remove(id)
        await audit("device.remove", outcome: "ok", detail: record.map { "\($0.platform) \($0.model)" })
        for hook in onDeviceRemoved { await hook(id) }
        await refreshDevices()
    }

    public func setGrant(_ permission: PermissionID, _ granted: Bool, for id: UUID) async {
        guard let registry, let record = await registry.device(id: id) else { return }
        var grants = record.grants.filter { $0 != permission }
        if granted { grants.append(permission) }
        await registry.setGrants(grants.sorted { $0.rawValue < $1.rawValue }, for: id)
        await audit("grants.change", outcome: granted ? "granted" : "removed", detail: permission.rawValue)
        await server?.refreshSessions(for: id)
        await refreshDevices()
    }

    /// The user chose "Pair again" after a store problem.
    public func startFreshDeviceList() async {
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
