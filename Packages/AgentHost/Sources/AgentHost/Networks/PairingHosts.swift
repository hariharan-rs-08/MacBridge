import AgentServer
import BridgeSecurity
import Darwin
import Foundation

/// Addresses to put in a pairing link: only what the listener can answer.
///
/// `LocalAddresses.current()` also lists VPN and link-local addresses. The
/// listener is bound to the default-route interface, which is never a tunnel,
/// and a Mac zone id (`fe80::…%en0`) is meaningless on the iPhone. Dialing
/// those sits in `.preparing` until the connection timeout.
enum PairingHosts {
    private static let tunnelPrefixes = ["utun", "ipsec", "ppp", "gif", "stf"]

    static func current() -> [String] {
        let entries = LocalAddresses.current()
        let routeInterface = defaultRouteInterface()
        let onListener = routeInterface.map { name in entries.filter { $0.interface == name } } ?? []
        let pool = onListener.isEmpty ? entries.filter { !isTunnel($0.interface) } : onListener
        let usable = pool.filter { isReachable($0.address) }
        let all = entries.map { "\($0.interface)=\($0.address)" }.joined(separator: ", ")
        if !usable.isEmpty {
            let chosen = usable.map(\.address)
            Log.network.info("Pairing hosts [\(chosen.joined(separator: ", "), privacy: .public)] from \(onListener.isEmpty ? "non-tunnel interfaces" : "default-route interface \(routeInterface ?? "?")", privacy: .public); candidates [\(all, privacy: .public)]")
            return chosen
        }
        let fallback = entries.filter { !isTunnel($0.interface) && AddressPolicy.classify($0.address) == .privateIPv4 }.map(\.address)
        if fallback.isEmpty {
            Log.network.error("No pairing host: no reachable private address; candidates [\(all, privacy: .public)]")
        } else {
            Log.network.info("Pairing hosts (fallback) [\(fallback.joined(separator: ", "), privacy: .public)]; candidates [\(all, privacy: .public)]")
        }
        return fallback
    }

    /// Private IPv4 and unique-local IPv6. Link-local and VPN ranges are not
    /// reachable from a phone on the same Wi-Fi.
    private static func isReachable(_ address: String) -> Bool {
        switch AddressPolicy.classify(address) {
        case .privateIPv4, .uniqueLocalIPv6: true
        default: false
        }
    }

    /// The interface the agent binds to (same skip-tunnel rule as `NetworkProvider`).
    private static func defaultRouteInterface() -> String? {
        for family in [AF_INET, AF_INET6] {
            guard let gateway = RoutingTable.defaultGateway(family: family),
                  let name = Interfaces.name(index: gateway.interfaceIndex),
                  !isTunnel(name)
            else { continue }
            return name
        }
        return nil
    }

    private static func isTunnel(_ name: String) -> Bool {
        tunnelPrefixes.contains { name.hasPrefix($0) }
    }
}
