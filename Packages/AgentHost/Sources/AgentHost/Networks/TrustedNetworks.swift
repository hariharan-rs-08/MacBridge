import AgentStore
import CryptoKit
import Foundation

/// What the agent can see of the network it's on (ADR-019): the interface
/// carrying the default route, its type, the router's hardware address and
/// the subnet. Never the Wi-Fi name (that needs Location permission).
public struct ObservedNetwork: Sendable, Equatable {
    public var interfaceName: String
    public var interfaceType: String          // "wifi", "ethernet", "other" (from NWPathMonitor, S3 finding 1)
    public var routerAddress: [UInt8]?         // nil: unreadable, fingerprint "less certain"
    public var subnet: String

    public init(interfaceName: String, interfaceType: String, routerAddress: [UInt8]?, subnet: String) {
        self.interfaceName = interfaceName
        self.interfaceType = interfaceType
        self.routerAddress = routerAddress
        self.subnet = subnet
    }

    public var certain: Bool { routerAddress != nil }

    /// SHA-256(salt ‖ type ‖ router ‖ subnet), hex.
    public func fingerprint(salt: Data) -> String {
        var input = salt
        input.append(Data(interfaceType.utf8))
        if let routerAddress { input.append(Data(routerAddress)) }
        input.append(Data(subnet.utf8))
        return SHA256.hash(data: input).map { String(format: "%02x", $0) }.joined()
    }
}

public struct TrustedNetwork: Codable, Sendable, Equatable, Identifiable {
    public var fingerprint: String
    public var label: String
    public var interfaceType: String
    public var certain: Bool
    public var addedAt: Date
    public var id: String { fingerprint }
}

/// `networks.json` (signed, docs 4.15): the salt, the trusted networks and
/// the "Share on every network" switch.
public struct NetworkTrust: Codable, Sendable, Equatable {
    public var salt: Data
    public var networks: [TrustedNetwork]
    public var shareOnEveryNetwork: Bool

    public static func fresh() -> NetworkTrust {
        NetworkTrust(salt: Data((0..<32).map { _ in UInt8.random(in: 0...255) }), networks: [], shareOnEveryNetwork: false)
    }

    public func isTrusted(_ network: ObservedNetwork) -> Bool {
        shareOnEveryNetwork || networks.contains { $0.fingerprint == network.fingerprint(salt: salt) }
    }

    public func trusted(_ network: ObservedNetwork) -> TrustedNetwork? {
        networks.first { $0.fingerprint == network.fingerprint(salt: salt) }
    }

    /// Adds the network (once) with a plain label the user can change.
    public mutating func trust(_ network: ObservedNetwork, label: String? = nil, now: Date = Date()) {
        let fingerprint = network.fingerprint(salt: salt)
        guard !networks.contains(where: { $0.fingerprint == fingerprint }) else { return }
        let kind = switch network.interfaceType {
        case "wifi": "Wi-Fi network"
        case "ethernet": "Ethernet network"
        default: "Network"
        }
        let defaultLabel = "\(kind), added \(now.formatted(date: .abbreviated, time: .omitted))"
        networks.append(TrustedNetwork(fingerprint: fingerprint, label: label ?? defaultLabel, interfaceType: network.interfaceType,
                                       certain: network.certain, addedAt: now))
    }

    public mutating func remove(_ fingerprint: String) {
        networks.removeAll { $0.fingerprint == fingerprint }
    }

    public mutating func rename(_ fingerprint: String, to label: String) {
        guard let index = networks.firstIndex(where: { $0.fingerprint == fingerprint }) else { return }
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        networks[index].label = String(trimmed.prefix(64))
    }
}
