import Darwin
import Foundation

/// Which addresses a companion may connect to (FR-02): addresses from
/// discovery, manual entry or a pairing link must be private, link-local or
/// user-VPN addresses. Host names are not accepted in pairing links.
///
/// IPv4: 10/8, 172.16/12, 192.168/16, 169.254/16 (link-local), 100.64/10 (CGNAT, used by VPNs such as Tailscale).
/// IPv6: fc00::/7 (unique local), fe80::/10 (link-local, optional `%zone`).
public enum AddressPolicy {
    public enum Kind: Sendable, Equatable {
        case privateIPv4, linkLocalIPv4, vpnIPv4, uniqueLocalIPv6, linkLocalIPv6
    }

    /// The kind of an allowed address, or nil if the address isn't allowed.
    public static func classify(_ text: String) -> Kind? {
        if let v4 = ipv4(text) {
            switch (v4[0], v4[1]) {
            case (10, _): return .privateIPv4
            case (172, 16...31): return .privateIPv4
            case (192, 168): return .privateIPv4
            case (169, 254): return .linkLocalIPv4
            case (100, 64...127): return .vpnIPv4
            default: return nil
            }
        }
        let parts = text.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count <= 2, let v6 = ipv6(String(parts[0])) else { return nil }
        if parts.count == 2 {
            // A zone is only meaningful (and allowed) on link-local addresses.
            guard v6[0] == 0xFE, v6[1] & 0xC0 == 0x80, !parts[1].isEmpty,
                  parts[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        }
        if v6[0] & 0xFE == 0xFC { return .uniqueLocalIPv6 }
        if v6[0] == 0xFE, v6[1] & 0xC0 == 0x80 { return .linkLocalIPv6 }
        return nil
    }

    public static func isAllowed(_ text: String) -> Bool { classify(text) != nil }

    /// Whether the agent accepts a connection from this source address (6.11):
    /// the FR-02 ranges, plus loopback, which is how USB pipes arrive (ADR-016).
    /// IPv4-mapped IPv6 addresses (`::ffff:192.168.1.5`) are judged as IPv4.
    public static func acceptsInbound(_ text: String) -> Bool {
        var address = text
        if address.lowercased().hasPrefix("::ffff:"), ipv4(String(address.dropFirst(7))) != nil {
            address = String(address.dropFirst(7))
        }
        if let v4 = ipv4(address), v4[0] == 127 { return true }
        if address == "::1" { return true }
        return isAllowed(address)
    }

    private static func ipv4(_ text: String) -> [UInt8]? {
        // Leading zeros ("192.168.001.1", "010.0.0.1") are refused: some parsers
        // read them as octal, so two programs could disagree about the address.
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) && ($0 == "0" || $0.first != "0") })
        else { return nil }
        var address = in_addr()
        guard text.count <= 15, inet_pton(AF_INET, text, &address) == 1 else { return nil }
        return withUnsafeBytes(of: address.s_addr) { Array($0) }   // network byte order
    }

    private static func ipv6(_ text: String) -> [UInt8]? {
        var address = in6_addr()
        guard text.count <= 39, inet_pton(AF_INET6, text, &address) == 1 else { return nil }
        return withUnsafeBytes(of: address) { Array($0) }
    }
}
