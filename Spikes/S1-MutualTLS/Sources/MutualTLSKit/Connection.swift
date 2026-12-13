import Foundation
import Network
import Security

/// TLS 1.3 parameters with a local identity and an SPKI-pinning verify block.
enum TLSConfig {
    static func parameters(
        identity: SecIdentity?,
        requireClientCertificate: Bool,
        queue: DispatchQueue,
        acceptPeer: @escaping @Sendable (String?) -> Bool
    ) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv13)
        if let identity, let secIdentity = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(options, secIdentity)
        }
        if requireClientCertificate {
            sec_protocol_options_set_peer_authentication_required(options, true)
        }
        // Self-signed peers: no system trust. Accept only by SPKI.
        sec_protocol_options_set_verify_block(options, { _, trust, complete in
            let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
            let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate]
            let pin = chain?.first.flatMap { try? SPKI.pin(of: $0) }
            let accepted = acceptPeer(pin)
            debugLog("verify block: peer pin \(pin ?? "nil") -> \(accepted)")
            complete(accepted)
        }, queue)
        return NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
    }

    /// The SPKI pin of the peer's leaf certificate, once the connection is ready.
    static func peerPin(of connection: NWConnection) -> String? {
        guard let metadata = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else {
            return nil
        }
        var leaf: SecCertificate?
        sec_protocol_metadata_access_peer_certificate_chain(metadata.securityProtocolMetadata) { certificate in
            if leaf == nil { leaf = sec_certificate_copy_ref(certificate).takeRetainedValue() }
        }
        return leaf.flatMap { try? SPKI.pin(of: $0) }
    }
}

/// Mac side: a listener that requires a client certificate and answers
/// "welcome <client pin>" to "hello".
public final class SpikeServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "spike.server")
    private let lock = NSLock()
    private var _clientPins: [String] = []

    /// Pins of clients that completed a round trip, in order.
    public var clientPins: [String] { lock.withLock { _clientPins } }

    /// - Parameter allowed: client pins to accept; `nil` accepts any certificate (pairing mode).
    public init(port: UInt16, identity: SpikeIdentity, allowed: Set<String>?) throws {
        let parameters = TLSConfig.parameters(
            identity: identity.identity, requireClientCertificate: true, queue: queue
        ) { pin in
            guard let pin else { return false }
            return allowed?.contains(pin) ?? true
        }
        parameters.allowLocalEndpointReuse = true
        listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port)!)
    }

    public func start() async throws {
        let once = Once()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: once.run { continuation.resume() }
                case let .failed(error): once.run { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
            listener.start(queue: queue)
        }
    }

    public func stop() { listener.cancel() }

    private func record(_ pin: String) { lock.withLock { _clientPins.append(pin) } }

    private func serve(_ connection: NWConnection) {
        connection.stateUpdateHandler = { [self] state in
            debugLog("server connection state: \(state)")
            guard case .ready = state else { return }
            let pin = TLSConfig.peerPin(of: connection) ?? "unknown"
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, _, _ in
                guard let data, String(decoding: data, as: UTF8.self).hasPrefix("hello") else {
                    connection.cancel()
                    return
                }
                self.record(pin)
                connection.send(content: Data("welcome \(pin)\n".utf8), completion: .contentProcessed { _ in })
            }
        }
        connection.start(queue: queue)
    }
}

public struct ClientResult: Sendable {
    public let succeeded: Bool
    public let handshakeMs: Double?   // start → TLS ready
    public let roundTripMs: Double    // start → reply received (or failure)
    public let detail: String
}

/// iPhone side: connect with a pinned server key, send "hello", expect "welcome".
/// TLS 1.3 lets a client reach `ready` before the server has checked the
/// client certificate, so success requires the full round trip.
public enum SpikeClient {
    public static func roundTrip(
        host: String, port: UInt16, identity: SpikeIdentity?, serverPin: String, timeout: TimeInterval = 5
    ) async -> ClientResult {
        let queue = DispatchQueue(label: "spike.client")
        let parameters = TLSConfig.parameters(
            identity: identity?.identity, requireClientCertificate: false, queue: queue
        ) { pin in pin == serverPin }
        let connection = NWConnection(
            host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: parameters
        )
        let start = DispatchTime.now()
        @Sendable func elapsed() -> Double { Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000 }

        let once = Once()
        let handshake = Box<Double?>(nil)
        return await withCheckedContinuation { continuation in
            @Sendable func finish(_ ok: Bool, _ detail: String) {
                once.run {
                    connection.cancel()
                    continuation.resume(returning: ClientResult(
                        succeeded: ok, handshakeMs: handshake.value, roundTripMs: elapsed(), detail: detail
                    ))
                }
            }
            connection.stateUpdateHandler = { state in
                debugLog("client state: \(state)")
                switch state {
                case .ready:
                    handshake.value = elapsed()
                    connection.send(content: Data("hello\n".utf8), completion: .contentProcessed { error in
                        if let error { finish(false, "send: \(error)") }
                    })
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, _, error in
                        if let data, String(decoding: data, as: UTF8.self).hasPrefix("welcome") {
                            finish(true, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
                        } else {
                            finish(false, "no welcome: \(error.map { "\($0)" } ?? "connection closed")")
                        }
                    }
                case let .failed(error): finish(false, "failed: \(error)")
                case let .waiting(error): finish(false, "waiting: \(error)")
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(false, "timeout after \(timeout) s") }
        }
    }
}

let debugEnabled = ProcessInfo.processInfo.environment["MTLS_DEBUG"] != nil
func debugLog(_ message: @autoclosure () -> String) {
    if debugEnabled { print("[debug] \(message())") }
}

/// Runs a closure at most once, from any thread.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ body: () -> Void) {
        let first = lock.withLock { () -> Bool in
            if done { return false }
            done = true
            return true
        }
        if first { body() }
    }
}

final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T
    init(_ value: T) { _value = value }
    var value: T {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}
