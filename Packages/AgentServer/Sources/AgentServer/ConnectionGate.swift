import BridgeCore
import Foundation

/// Limits for peers that haven't authenticated yet (docs 6.11).
public struct ConnectionLimits: Sendable, Equatable {
    /// Unauthenticated connections open at once from one address.
    public var perAddress = 4
    /// Unauthenticated connections open at once in total.
    public var total = 16
    /// `pair.claim` requests per address per minute.
    public var claimsPerMinute = 5

    public init() {}
}

/// Counts unauthenticated connections and pairing claims per source address.
/// A connection over a limit is closed before TLS starts, so a flood costs
/// the agent almost nothing.
actor ConnectionGate {
    let limits: ConnectionLimits
    private let clock: any BridgeClock
    private var open: [String: Int] = [:]
    private var openTotal = 0
    private var claims: [String: [TimeInterval]] = [:]

    init(limits: ConnectionLimits, clock: any BridgeClock) {
        self.limits = limits
        self.clock = clock
    }

    func admit(_ address: String) -> Bool {
        guard openTotal < limits.total else {
            Log.server.error("Connection gate full: \(self.openTotal, privacy: .public) unauthenticated connections open (limit \(self.limits.total, privacy: .public)); refusing \(address, privacy: .public)")
            return false
        }
        guard open[address, default: 0] < limits.perAddress else {
            Log.server.info("Refusing \(address, privacy: .public): \(self.limits.perAddress, privacy: .public) unauthenticated connections already open from it")
            return false
        }
        open[address, default: 0] += 1
        openTotal += 1
        return true
    }

    func release(_ address: String) {
        guard let count = open[address], count > 0 else { return }
        open[address] = count == 1 ? nil : count - 1
        openTotal -= 1
    }

    func allowClaim(from address: String) -> Bool {
        let now = clock.now
        var recent = claims[address, default: []].filter { now - $0 < 60 }
        guard recent.count < limits.claimsPerMinute else {
            claims[address] = recent
            Log.pairing.info("pair.claim rate limit hit for \(address, privacy: .public) (\(self.limits.claimsPerMinute, privacy: .public) per minute)")
            return false
        }
        recent.append(now)
        claims[address] = recent
        if claims.count > 1024 { claims = claims.filter { !$0.value.isEmpty && now - $0.value.last! < 60 } }
        return true
    }

    var unauthenticatedCount: Int { openTotal }
}
