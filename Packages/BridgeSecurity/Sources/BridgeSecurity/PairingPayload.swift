import Foundation

/// What the Mac's pairing QR code carries (ADR-013):
///
///     macbridge://pair?v=1&n=<Mac name>&a=<agentID>&fp=<agent SPKI pin>&h=<host1,host2>&p=<port>&c=<one-time code>
///
/// The same fields may come in the URL fragment (`macbridge://pair#v=1&…`), the
/// form a web link would use so the values never reach a server. Parsing is
/// strict: anything malformed, unknown in version, or pointing outside the
/// private address ranges is refused as a whole.
public struct PairingPayload: Sendable, Equatable {
    public static let scheme = "macbridge"
    public static let maxHosts = 8
    public static let maxNameLength = 64

    public var macName: String
    public var agentID: UUID
    public var agentPin: SPKIPin
    public var hosts: [String]
    public var port: UInt16
    public var code: PairingCode

    public init(macName: String, agentID: UUID, agentPin: SPKIPin, hosts: [String], port: UInt16, code: PairingCode) {
        self.macName = Self.sanitize(macName)
        self.agentID = agentID
        self.agentPin = agentPin
        self.hosts = hosts
        self.port = port
        self.code = code
    }

    public enum Refusal: Error, Equatable, Sendable {
        case notAPairingLink
        case unsupportedVersion(String?)
        case missing(String)
        case invalid(String)
        case addressNotAllowed(String)
        case tooManyHosts
    }

    /// The link to put in the QR code. Hosts that aren't allowed are left out.
    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = "pair"
        components.queryItems = [
            URLQueryItem(name: "v", value: "1"),
            URLQueryItem(name: "n", value: macName),
            URLQueryItem(name: "a", value: agentID.uuidString),
            URLQueryItem(name: "fp", value: agentPin.rawValue),
            URLQueryItem(name: "h", value: hosts.filter(AddressPolicy.isAllowed).prefix(Self.maxHosts).joined(separator: ",")),
            URLQueryItem(name: "p", value: String(port)),
            URLQueryItem(name: "c", value: code.text),
        ]
        return components.url!
    }

    /// The same link sent over the USB cable (docs 7.4, USB pairing). It may
    /// carry no addresses: the Mac can be on an untrusted network or offline.
    public var usbOfferLink: String { url.absoluteString }

    /// Parses a link that came over the USB cable: like `parse`, but an empty
    /// address list is allowed.
    public static func parseUSBOffer(_ text: String) throws(Refusal) -> PairingPayload {
        do {
            let payload = try parseLink(text, requireHosts: false)
            Log.pairing.info("USB pairing offer accepted: agent \(payload.agentID.uuidString, privacy: .public), \(payload.hosts.count, privacy: .public) hosts, port \(payload.port, privacy: .public)")
            return payload
        } catch {
            Log.pairing.error("USB pairing offer refused: \(error.logDescription, privacy: .public)")
            throw error
        }
    }

    public static func parse(_ text: String) throws(Refusal) -> PairingPayload {
        do {
            let payload = try parseLink(text)
            Log.pairing.info("Pairing link accepted: agent \(payload.agentID.uuidString, privacy: .public), \(payload.hosts.count, privacy: .public) hosts, port \(payload.port, privacy: .public)")
            return payload
        } catch {
            Log.pairing.error("Pairing link refused: \(error.logDescription, privacy: .public)")
            throw error
        }
    }

    private static func parseLink(_ text: String, requireHosts: Bool = true) throws(Refusal) -> PairingPayload {
        guard text.utf8.count <= 2048,
              let components = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == scheme, components.host?.lowercased() == "pair",
              components.path.isEmpty || components.path == "/"
        else { throw .notAPairingLink }

        var items = components.queryItems ?? []
        if items.isEmpty, let fragment = components.percentEncodedFragment {
            // Re-parse the still-encoded fragment as a query. Never assign it to
            // `percentEncodedQuery`: that traps (crashes the app) on characters
            // it doesn't accept, and a QR code is untrusted input.
            guard let fragmentComponents = URLComponents(string: "\(scheme)://pair?\(fragment)") else {
                throw .notAPairingLink
            }
            items = fragmentComponents.queryItems ?? []
        }
        var fields: [String: String] = [:]
        for item in items {
            guard fields[item.name] == nil else { throw .invalid("\(item.name) appears twice") }
            fields[item.name] = item.value ?? ""
        }

        guard fields["v"] == "1" else { throw .unsupportedVersion(fields["v"]) }
        func required(_ key: String) throws(Refusal) -> String {
            guard let value = fields[key], !value.isEmpty else { throw .missing(key) }
            return value
        }

        guard let agentID = UUID(uuidString: try required("a")) else { throw .invalid("a") }
        guard let pin = SPKIPin(rawValue: try required("fp")) else { throw .invalid("fp") }
        guard let code = PairingCode(text: try required("c")) else { throw .invalid("c") }
        guard let portNumber = Int(try required("p")), (1...65_535).contains(portNumber) else { throw .invalid("p") }

        let hostField = requireHosts ? try required("h") : (fields["h"] ?? "")
        let hosts = hostField.isEmpty && !requireHosts
            ? [] : hostField.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard hosts.count <= maxHosts else { throw .tooManyHosts }
        for host in hosts where !AddressPolicy.isAllowed(host) {
            throw .addressNotAllowed(String(host.prefix(64)))
        }

        return PairingPayload(macName: fields["n"] ?? "Mac", agentID: agentID, agentPin: pin, hosts: hosts,
                              port: UInt16(portNumber), code: code)
    }

    /// Control characters removed, whitespace trimmed, at most 64 characters.
    static func sanitize(_ name: String) -> String {
        let cleaned = String(name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespaces)
        let short = String(cleaned.prefix(maxNameLength))
        return short.isEmpty ? "Mac" : short
    }
}

extension PairingPayload.Refusal {
    /// The refusal without any value taken from the link (field names only).
    var logDescription: String {
        switch self {
        case .notAPairingLink: "not a pairing link"
        case .unsupportedVersion: "unsupported version"
        case let .missing(field): "missing \(field)"
        case let .invalid(detail): "invalid \(detail)"
        case .addressNotAllowed: "address not allowed"
        case .tooManyHosts: "too many hosts"
        }
    }
}
