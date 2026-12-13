import BridgeSecurity
import Darwin
import Foundation

/// This Mac's addresses that a companion may use (FR-02), for the pairing
/// link: private, link-local and VPN ranges only, IPv4 first, at most 8.
public enum LocalAddresses {
    public struct Entry: Sendable, Equatable {
        public var interface: String
        public var address: String
    }

    public static func current() -> [Entry] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var entries: [Entry] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(pointer.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0,
                  let address = pointer.pointee.ifa_addr else { continue }
            let family = Int32(address.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let length = socklen_t(family == AF_INET ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size)
            guard getnameinfo(address, length, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = String(cString: host)
            let name = String(cString: pointer.pointee.ifa_name)
            entries.append(Entry(interface: name, address: text))
        }
        return select(entries)
    }

    /// Keeps allowed addresses, IPv4 before IPv6, without duplicates.
    /// Peer-to-peer links (AirDrop `awdl`, `llw`) never reach a companion, and
    /// a tunnel's link-local address is useless; a tunnel's VPN address
    /// (for example 100.64/10) is kept.
    static func select(_ entries: [Entry]) -> [Entry] {
        var seen = Set<String>()
        let allowed = entries.filter { entry in
            if entry.interface.hasPrefix("awdl") || entry.interface.hasPrefix("llw") { return false }
            if entry.interface.hasPrefix("utun"), AddressPolicy.classify(entry.address) == .linkLocalIPv6 { return false }
            return AddressPolicy.isAllowed(entry.address) && seen.insert(entry.address).inserted
        }
        let v4 = allowed.filter { !$0.address.contains(":") }
        let v6 = allowed.filter { $0.address.contains(":") }
        return Array((v4 + v6).prefix(8))
    }
}
