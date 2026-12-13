import Foundation

/// What the Mac's QR code carries for the S1 spike. Shaped like the ADR-013
/// pairing link (hosts, port, agent SPKI pin), minus the one-time code, which
/// the spike doesn't need.
///
/// `macbridge-spike://s1?v=1&n=<Mac name>&h=<host1,host2>&p=<port>&fp=<pin>`
public struct PairingLink: Sendable, Equatable {
    public static let scheme = "macbridge-spike"

    public var macName: String
    public var hosts: [String]
    public var port: UInt16
    public var pin: String

    public init(macName: String, hosts: [String], port: UInt16, pin: String) {
        self.macName = macName
        self.hosts = hosts
        self.port = port
        self.pin = pin
    }

    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = "s1"
        components.queryItems = [
            URLQueryItem(name: "v", value: "1"),
            URLQueryItem(name: "n", value: macName),
            URLQueryItem(name: "h", value: hosts.joined(separator: ",")),
            URLQueryItem(name: "p", value: String(port)),
            URLQueryItem(name: "fp", value: pin),
        ]
        return components.url!
    }

    /// Parses and validates a scanned string. Returns nil for anything that is
    /// not a complete, well-formed spike link.
    public static func parse(_ string: String) -> PairingLink? {
        guard string.count <= 1024,
              let components = URLComponents(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme == scheme, components.host == "s1"
        else { return nil }
        var values: [String: String] = [:]
        for item in components.queryItems ?? [] { values[item.name] = item.value }
        guard values["v"] == "1",
              let portText = values["p"], let port = UInt16(portText), port > 0,
              let pin = values["fp"], pin.count == 43,
              pin.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }),
              let hostList = values["h"]
        else { return nil }
        let hosts = hostList.split(separator: ",").map(String.init).filter(isPlausibleHost).prefix(8)
        guard !hosts.isEmpty else { return nil }
        let name = String((values["n"] ?? "Mac").filter { !$0.isNewline && !$0.isASCIIControl }.prefix(64))
        return PairingLink(macName: name, hosts: Array(hosts), port: port, pin: pin)
    }

    private static func isPlausibleHost(_ host: String) -> Bool {
        !host.isEmpty && host.count <= 253
            && host.allSatisfy { $0.isLetter || $0.isNumber || ".:-%".contains($0) }
    }
}

private extension Character {
    var isASCIIControl: Bool { asciiValue.map { $0 < 0x20 || $0 == 0x7F } ?? false }
}
