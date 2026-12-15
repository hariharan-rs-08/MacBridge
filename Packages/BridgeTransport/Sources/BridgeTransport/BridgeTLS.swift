import BridgeSecurity
import Foundation
import Network
import Security

/// TLS 1.3 with mutual authentication and SPKI pinning (docs 6.5, ADR-013),
/// with `BridgeFramer` on top. Both apps use these parameters for every
/// transport.
public enum BridgeTLS {
    /// The agent's listener: presents the agent identity and requires a client
    /// certificate. Any well-formed P-256 certificate is accepted here; whether
    /// the device is known is decided by the session layer, so it can answer
    /// `auth.device_unknown` / `auth.device_revoked` clearly (6.5).
    public static func serverParameters(identity: SecIdentity, queue: DispatchQueue) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        base(options, identity: identity)
        sec_protocol_options_set_peer_authentication_required(options, true)
        sec_protocol_options_set_verify_block(options, { _, trust, complete in
            let accepted = leafPin(trust) != nil
            if accepted {
                Log.tls.debug("Client certificate accepted (P-256 key)")
            } else {
                Log.tls.error("Client certificate rejected: no P-256 leaf certificate")
            }
            complete(accepted)
        }, queue)
        return parameters(tls)
    }

    /// The companion: presents the device identity and accepts the agent only
    /// if its key matches `agentPin`. No system trust, no fallback.
    /// `onPeerPin` reports what the agent presented, so a mismatch can be told
    /// apart from a network failure (`IdentityChanged`, 4.6).
    public static func clientParameters(
        identity: SecIdentity, agentPin: SPKIPin, queue: DispatchQueue,
        connectionTimeout: Int = 10,
        onPeerPin: @escaping @Sendable (SPKIPin?) -> Void = { _ in }
    ) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        base(options, identity: identity)
        sec_protocol_options_set_verify_block(options, { _, trust, complete in
            let pin = leafPin(trust)
            onPeerPin(pin)
            if pin == nil {
                Log.tls.error("Agent certificate rejected: no P-256 leaf certificate")
            } else if pin != agentPin {
                Log.tls.error("Agent certificate rejected: key doesn't match the paired Mac's pin")
            } else {
                Log.tls.debug("Agent certificate matches the pinned key")
            }
            complete(pin == agentPin)
        }, queue)
        return parameters(tls, connectionTimeout: connectionTimeout)
    }

    /// The pin of the certificate the peer presented, once the connection is ready.
    public static func peerPin(of connection: NWConnection) -> SPKIPin? {
        guard let metadata = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else {
            return nil
        }
        var leaf: SecCertificate?
        sec_protocol_metadata_access_peer_certificate_chain(metadata.securityProtocolMetadata) { certificate in
            if leaf == nil { leaf = sec_certificate_copy_ref(certificate).takeRetainedValue() }
        }
        return leaf.flatMap { SPKIPin(certificate: $0) }
    }

    // MARK: - Private

    private static func base(_ options: sec_protocol_options_t, identity: SecIdentity) {
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv13)
        if let secIdentity = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(options, secIdentity)
        }
    }

    private static func parameters(_ tls: NWProtocolTLS.Options, connectionTimeout: Int = 10) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = connectionTimeout
        let parameters = NWParameters(tls: tls, tcp: tcp)
        BridgeFramer.add(to: parameters)
        return parameters
    }

    private static func leafPin(_ trust: sec_trust_t) -> SPKIPin? {
        let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
        guard let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate], let leaf = chain.first else {
            return nil
        }
        return SPKIPin(certificate: leaf)
    }
}
