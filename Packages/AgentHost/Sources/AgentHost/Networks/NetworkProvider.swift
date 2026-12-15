import Darwin
import Foundation
import Network

/// Where the controller learns about the current network and its changes.
public protocol NetworkProvider: Sendable {
    /// The network carrying the default route, or nil when offline.
    func current() async -> ObservedNetwork?
    /// The Network.framework interface to bind the listener to.
    func interface(named name: String) async -> NWInterface?
    /// Fires when the path changes (ADR-019: listeners follow within 2 s).
    var changes: AsyncStream<Void> { get }
}

/// A fixed network, for tests and previews.
public final class FixedNetworkProvider: NetworkProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var network: ObservedNetwork?
    public let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    public init(_ network: ObservedNetwork?) {
        self.network = network
        (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    }

    public func current() async -> ObservedNetwork? { lock.withLock { network } }
    public func interface(named name: String) async -> NWInterface? { nil }

    /// Moves to another network and reports the change.
    public func move(to network: ObservedNetwork?) {
        lock.withLock { self.network = network }
        continuation.yield()
    }

    public static let home = ObservedNetwork(interfaceName: "en0", interfaceType: "wifi",
                                             routerAddress: [0x02, 0, 0, 0, 0, 1], subnet: "192.168.1.0/24")
    public static let cafe = ObservedNetwork(interfaceName: "en0", interfaceType: "wifi",
                                             routerAddress: [0x02, 0, 0, 0, 0, 2], subnet: "10.0.0.0/24")
}

/// The real Mac: the routing table (S3) and NWPathMonitor.
public final class SystemNetworkProvider: NetworkProvider, @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var path: NWPath?
    public let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    public init() {
        (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let first = self.lock.withLock { () -> Bool in
                defer { self.path = path }
                return self.path == nil
            }
            Log.network.debug("Path update: \(String(describing: path.status), privacy: .public), interfaces [\(path.availableInterfaces.map(\.name).joined(separator: ", "), privacy: .public)]")
            if !first { self.continuation.yield() }
        }
        monitor.start(queue: DispatchQueue(label: "macbridge.networks"))
    }

    deinit { monitor.cancel() }

    public func current() async -> ObservedNetwork? {
        let path = await waitForPath()
        return Self.observe(path: path)
    }

    public func interface(named name: String) async -> NWInterface? {
        await waitForPath()?.availableInterfaces.first { $0.name == name }
    }

    private func waitForPath() async -> NWPath? {
        for _ in 0..<50 {
            if let path = lock.withLock({ path }) { return path }
            try? await Task.sleep(for: .milliseconds(20))
        }
        Log.network.error("No network path from NWPathMonitor after 1 s")
        return nil
    }

    static func observe(path: NWPath?) -> ObservedNetwork? {
        for family in [AF_INET, AF_INET6] {
            guard let gateway = RoutingTable.defaultGateway(family: family),
                  let name = Interfaces.name(index: gateway.interfaceIndex),
                  // VPN and tunnel interfaces are trusted separately (ADR-019, S3 finding 2).
                  !["utun", "ipsec", "ppp", "gif", "stf"].contains(where: { name.hasPrefix($0) })
            else { continue }
            var router = RoutingTable.linkLayerAddress(of: gateway)
            if router == nil {
                NeighbourProbe.poke(gateway)
                for _ in 0..<10 where router == nil {
                    usleep(100_000)
                    router = RoutingTable.linkLayerAddress(of: gateway)
                }
                if router == nil {
                    Log.network.info("Router hardware address unreadable on \(name, privacy: .public); network fingerprint less certain")
                }
            }
            let type: String = switch path?.availableInterfaces.first(where: { $0.name == name })?.type {
            case .wifi: "wifi"
            case .wiredEthernet: "ethernet"
            default: "other"
            }
            return ObservedNetwork(interfaceName: name, interfaceType: type, routerAddress: router,
                                   subnet: Interfaces.ipv4Subnet(of: name) ?? "v6-only")
        }
        Log.network.info("No default route outside tunnels: offline")
        return nil
    }
}
