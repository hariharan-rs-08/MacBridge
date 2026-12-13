# S1: Mutual TLS with self-signed P-256 identities

- **Question:** Can Network.framework run TLS 1.3 with mutual authentication between the Mac agent and an iPhone, using self-signed P-256 certificates (swift-certificates) and SPKI pinning on both sides? Does it work with a Secure Enclave key on the iPhone? (ADR-013, R-20)
- **Status:** Mac loopback **passed** (2026-12-12). iPhone run **pending** (needs a development signing team).

## Method

- `MutualTLSKit`: P-256 key in the Keychain, self-signed certificate from swift-certificates 1.22.0, `SecIdentity`, TLS 1.3 only, `sec_protocol_options_set_verify_block` accepting the peer only by SPKI pin. The server sets `peer_authentication_required`.
- `mtls selftest`: listener and client in one process on 127.0.0.1, four cases, then 20 timed handshakes.
- iPhone app (`iOS/`): the same kit on the device, against `mtls server` on the Mac.

## Mac loopback result (MacBook, Apple silicon, macOS 26.7.3, Xcode 27.2)

| Case | Expected | Result | Error seen |
|---|---|---|---|
| Paired device, correct Mac pin | accept | accepted | – |
| Wrong Mac pin (impostor Mac) | refuse | refused before the handshake completes | -9808 (client verify block said no) |
| Unknown device certificate | refuse | refused **after** the client reported `ready` | -9825 |
| No device certificate | refuse | refused | -9829 |

- The server reads the client's pin from the TLS session metadata after `ready`.
- The pin was cross-checked with openssl (`x509 -pubkey | pkey -outform der | sha256`): identical.
- Loopback handshake: median 117 ms, p95 120 ms. One ECDSA signature with a file-Keychain key took about 60 ms, which explains most of it; S2 measures the data-protection Keychain.

## Findings for Phase 1

1. **Identity lookup.** On the macOS file-based Keychain, a `kSecClassIdentity` query filtered by `kSecAttrLabel` ignored the label and returned an unrelated RSA signing identity, so TLS stalled. Fix used: `SecIdentityCreateWithCertificate` with our own certificate on macOS. On iOS, accept a found identity only if its certificate bytes equal ours. `BridgeSecurity` must do the same.
2. **TLS 1.3 client `ready` is not acceptance.** With an unknown device certificate the client reached `ready` and was refused afterwards. A connection counts as authenticated only after the first response (`session.hello` → `Welcome`), as in 4.6/ADR-013.
3. **Error mapping.** Pin mismatch on the client surfaces as -9808 → map to `conn.identity_changed`. Server refusals reach the client as -9825/-9829 on the first receive → map to `auth.device_unknown` only if the agent can say so; otherwise `conn.unreachable`.

## iPhone run (pending)

Needs `Config/Signing.local.xcconfig` with a development team. Then:

1. On the Mac: `.build/debug/mtls server --port 47900`; copy the printed Mac pin.
2. `cd iOS && xcodegen generate`; run `S1Spike` on the iPhone 17 Pro Max from Xcode.
3. In the app: Mac's IP and port, paste the pin, choose **secureEnclave**, **Create identity**, **Connect once**, then **Measure 20 handshakes**.
4. Repeat with **software**.
5. Restart the server with `--allow <device pin>` for the software identity and connect with the Secure Enclave one: must be refused. **Connect without identity**: must be refused.
6. Repeat steps 3–4 on the iPad.

Record per device: OS version, storage, OK/refused, median handshake.

## Decision

Pending the iPhone run. If the Secure Enclave key works as a TLS client identity, ADR-013 keeps "Secure Enclave"; otherwise the software Keychain key (this device only) is the fallback, as R-20 already allows.
