import Foundation
import Network

/// Bonjour advertising and browsing for `_macbridge._tcp` (docs 5.1, 7.2).
/// Discovery is a hint only, never authentication.
public enum BridgeDiscoveryModule {
    public static let name = "BridgeDiscovery"
}

public enum BridgeService {
    public static let type = "_macbridge._tcp"
    public static let defaultPort: UInt16 = 47800
}

/// The TXT record (docs 5.1): the agent ID, so a companion can mark a result
/// as paired, and the protocol range. Never keys, codes or user data.
public struct ServiceAdvert: Sendable, Equatable {
    public static let txtVersion = "1"
    public var agentID: UUID
    public var protocolMin: Int
    public var protocolMax: Int

    public init(agentID: UUID, protocolMin: Int, protocolMax: Int) {
        self.agentID = agentID
        self.protocolMin = protocolMin
        self.protocolMax = protocolMax
    }

    public var txtRecord: NWTXTRecord {
        var record = NWTXTRecord()
        record["v"] = Self.txtVersion
        record["id"] = agentID.uuidString
        record["pv"] = "\(protocolMin)-\(protocolMax)"
        return record
    }

    /// Reads a TXT record; nil when it isn't ours or is malformed.
    public init?(_ record: NWTXTRecord) {
        guard record["v"] == Self.txtVersion,
              let id = record["id"].flatMap(UUID.init(uuidString:)),
              let range = record["pv"]?.split(separator: "-"), range.count == 2,
              let low = Int(range[0]), let high = Int(range[1]), 0 < low, low <= high, high < 1000 else { return nil }
        self.init(agentID: id, protocolMin: low, protocolMax: high)
    }
}

/// A Mac found on the network.
public struct DiscoveredMac: Sendable, Equatable, Identifiable {
    public var id: UUID { advert.agentID }
    public var name: String
    public var advert: ServiceAdvert
    public var endpoint: NWEndpoint

    public init(name: String, advert: ServiceAdvert, endpoint: NWEndpoint) {
        self.name = name
        self.advert = advert
        self.endpoint = endpoint
    }
}

public enum DiscoveryState: Sendable, Equatable {
    case browsing([DiscoveredMac])
    /// iOS Local Network permission was denied (`discovery.local_network_denied`, UX I2).
    case localNetworkDenied
    case failed(String)
}

/// Browses for Macs and reports the current list. Results with a missing or
/// malformed TXT record are ignored; duplicates of one agent ID keep the
/// first (an agent advertises once per trusted interface).
public final class MacBrowser: @unchecked Sendable {
    public let updates: AsyncStream<DiscoveryState>
    private let continuation: AsyncStream<DiscoveryState>.Continuation
    private let browser: NWBrowser
    private let queue = DispatchQueue(label: "macbridge.browser")

    public init() {
        (updates, continuation) = AsyncStream.makeStream(of: DiscoveryState.self, bufferingPolicy: .bufferingNewest(1))
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        browser = NWBrowser(for: .bonjourWithTXTRecord(type: BridgeService.type, domain: "local."), using: parameters)
        browser.browseResultsChangedHandler = { [continuation] results, _ in
            let macs = Self.macs(from: results)
            Log.discovery.info("Browse results: \(macs.count, privacy: .public) Macs (\(results.count - macs.count, privacy: .public) results ignored): [\(macs.map { "\($0.advert.agentID.uuidString) \($0.name)" }.joined(separator: ", "))]")
            continuation.yield(.browsing(macs))
        }
        browser.stateUpdateHandler = { [continuation] state in
            switch state {
            case .ready:
                Log.discovery.info("Browsing for \(BridgeService.type, privacy: .public)")
            case .cancelled:
                Log.discovery.debug("Browser cancelled")
            case let .waiting(error), let .failed(error):
                if Self.isPolicyDenied(error) {
                    Log.discovery.error("Browsing denied by policy: Local Network permission is off")
                } else {
                    Log.discovery.error("Browser \(String(describing: state), privacy: .public): \(String(describing: error), privacy: .public)")
                }
                continuation.yield(Self.isPolicyDenied(error) ? .localNetworkDenied : .failed("\(error)"))
            default:
                break
            }
        }
    }

    public func start() {
        Log.discovery.info("Starting browser for \(BridgeService.type, privacy: .public)")
        browser.start(queue: queue)
    }

    public func stop() {
        Log.discovery.info("Stopping browser")
        browser.cancel()
        continuation.finish()
    }

    static func macs(from results: Set<NWBrowser.Result>) -> [DiscoveredMac] {
        var seen = Set<UUID>()
        var macs: [DiscoveredMac] = []
        for result in results {
            guard case let .service(name, _, _, _) = result.endpoint,
                  case let .bonjour(record) = result.metadata,
                  let advert = ServiceAdvert(record), seen.insert(advert.agentID).inserted else { continue }
            macs.append(DiscoveredMac(name: name, advert: advert, endpoint: result.endpoint))
        }
        return macs.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public static func isPolicyDenied(_ error: NWError) -> Bool {
        if case let .dns(code) = error { return code == -65570 }   // kDNSServiceErr_PolicyDenied
        return false
    }
}
