import Darwin
import Foundation

/// Reads the BSD routing table through sysctl (route(4)); no permission needed.
/// From spike S3 (ADR-019).
enum RoutingTable {
    struct Gateway: Equatable {
        let family: Int32          // AF_INET or AF_INET6
        let address: [UInt8]       // 4 or 16 bytes (IPv6 scope bytes cleared)
        let interfaceIndex: UInt16

        var text: String {
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            var bytes = address
            _ = inet_ntop(family, &bytes, &buffer, socklen_t(buffer.count))
            return String(cString: buffer)
        }
    }

    /// The default route's gateway for an address family.
    static func defaultGateway(family: Int32) -> Gateway? {
        for message in messages(family: family, flags: RTF_GATEWAY) {
            guard message.flags & RTF_GATEWAY != 0,
                  let destination = message.addresses[RTAX_DST],
                  isAllZero(destination, family: family),
                  let gateway = message.addresses[RTAX_GATEWAY],
                  let bytes = ipBytes(gateway, family: family)
            else { continue }
            // A default route has no netmask, or an all-zero one.
            if let mask = message.addresses[RTAX_NETMASK], !maskIsZero(mask) { continue }
            return Gateway(family: family, address: bytes, interfaceIndex: message.index)
        }
        return nil
    }

    /// Link-layer (hardware) address for a neighbour, from the ARP (IPv4) or
    /// NDP (IPv6) table. Nil if the entry isn't cached right now.
    static func linkLayerAddress(of gateway: Gateway) -> [UInt8]? {
        for message in messages(family: gateway.family, flags: RTF_LLINFO) {
            guard let destination = message.addresses[RTAX_DST],
                  let bytes = ipBytes(destination, family: gateway.family), bytes == gateway.address,
                  let link = message.addresses[RTAX_GATEWAY], link.count >= 8,
                  Int32(link[1]) == AF_LINK
            else { continue }
            // sockaddr_dl: len, family, index(2), type, nlen, alen, slen, data[nlen + alen]
            let nameLength = Int(link[5]), addressLength = Int(link[6])
            let start = 8 + nameLength
            guard addressLength == 6, link.count >= start + addressLength else { continue }
            return Array(link[start..<start + addressLength])
        }
        return nil
    }

    // MARK: - Routing messages

    private struct Message {
        let flags: Int32
        let index: UInt16
        let addresses: [Int32: [UInt8]]   // RTAX_* -> raw sockaddr bytes
    }

    private static func messages(family: Int32, flags: Int32) -> [Message] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, family, NET_RT_FLAGS, flags]
        var length = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0 else { return [] }

        var result: [Message] = []
        let headerSize = MemoryLayout<rt_msghdr>.size
        var offset = 0
        while offset + headerSize <= length {
            let header = buffer.withUnsafeBytes {
                $0.loadUnaligned(fromByteOffset: offset, as: rt_msghdr.self)
            }
            let messageLength = Int(header.rtm_msglen)
            guard messageLength > 0, offset + messageLength <= length else { break }
            var addresses: [Int32: [UInt8]] = [:]
            var cursor = offset + headerSize
            for slot in 0..<RTAX_MAX where header.rtm_addrs & (1 << slot) != 0 {
                guard cursor < offset + messageLength else { break }
                let saLength = Int(buffer[cursor])
                let end = min(cursor + max(saLength, 1), offset + messageLength)
                addresses[slot] = Array(buffer[cursor..<end])
                cursor += roundUp(saLength)
            }
            result.append(Message(flags: header.rtm_flags, index: header.rtm_index, addresses: addresses))
            offset += messageLength
        }
        return result
    }

    /// Darwin aligns sockaddrs in routing messages to 4 bytes.
    private static func roundUp(_ length: Int) -> Int {
        length > 0 ? 1 + ((length - 1) | (MemoryLayout<UInt32>.size - 1)) : MemoryLayout<UInt32>.size
    }

    private static func ipBytes(_ sa: [UInt8], family: Int32) -> [UInt8]? {
        guard sa.count >= 2, Int32(sa[1]) == family else { return nil }
        if family == AF_INET, sa.count >= 8 { return Array(sa[4..<8]) }
        if family == AF_INET6, sa.count >= 24 {
            var bytes = Array(sa[8..<24])
            // KAME: link-local addresses carry the scope (interface) in bytes 2–3.
            if bytes[0] == 0xFE, bytes[1] & 0xC0 == 0x80 { bytes[2] = 0; bytes[3] = 0 }
            return bytes
        }
        return nil
    }

    private static func isAllZero(_ sa: [UInt8], family: Int32) -> Bool {
        // A short sockaddr (sa_len 0 or truncated) also means "default".
        guard let bytes = ipBytes(sa, family: family) else { return sa.count <= 4 || sa.dropFirst(2).allSatisfy { $0 == 0 } }
        return bytes.allSatisfy { $0 == 0 }
    }

    private static func maskIsZero(_ sa: [UInt8]) -> Bool {
        sa.count <= 4 || sa.dropFirst(4).allSatisfy { $0 == 0 }
    }
}

/// Interface details from getifaddrs.
enum Interfaces {
    static func name(index: UInt16) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
        return if_indextoname(UInt32(index), &buffer).map { _ in String(cString: buffer) }
    }

    /// IPv4 subnet ("192.168.1.0/24") of an interface, if it has one.
    static func ipv4Subnet(of interface: String) -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard String(cString: entry.ifa_name) == interface,
                  let addr = entry.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  let mask = entry.ifa_netmask
            else { continue }
            let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            let netmask = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            var network = in_addr(s_addr: ip & netmask)
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &network, &buffer, socklen_t(buffer.count))
            return "\(String(cString: buffer))/\(UInt32(bigEndian: netmask).nonzeroBitCount)"
        }
        return nil
    }
}

/// Sends one UDP datagram to the gateway (discard port) so the kernel
/// resolves its hardware address when the ARP/NDP entry has expired.
enum NeighbourProbe {
    static func poke(_ gateway: RoutingTable.Gateway) {
        let fd = socket(gateway.family, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return }
        defer { close(fd) }
        let payload: [UInt8] = [0]
        if gateway.family == AF_INET {
            var sa = sockaddr_in()
            sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            sa.sin_family = sa_family_t(AF_INET)
            sa.sin_port = in_port_t(9).bigEndian
            gateway.address.withUnsafeBytes { memcpy(&sa.sin_addr, $0.baseAddress!, 4) }
            _ = withUnsafePointer(to: &sa) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, payload, payload.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        } else {
            var sa = sockaddr_in6()
            sa.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            sa.sin6_family = sa_family_t(AF_INET6)
            sa.sin6_port = in_port_t(9).bigEndian
            sa.sin6_scope_id = UInt32(gateway.interfaceIndex)
            gateway.address.withUnsafeBytes { memcpy(&sa.sin6_addr, $0.baseAddress!, 16) }
            _ = withUnsafePointer(to: &sa) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, payload, payload.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
        }
    }
}
