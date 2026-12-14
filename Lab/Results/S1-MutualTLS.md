# S1: Mutual TLS with self-signed P-256 identities

> Now part of the MacBridgeLab package, see [`Lab/README.md`](../README.md). Commands written `mblab …` run the lab tool: `xcrun swift run --package-path Lab mblab …` from the repository root. Names were updated when the spikes were merged; the findings are as recorded.

- **Question:** Can Network.framework run TLS 1.3 with mutual authentication between the Mac agent and an iPhone, using self-signed P-256 certificates (swift-certificates) and SPKI pinning on both sides? Does it work with a Secure Enclave key on the iPhone? (ADR-013, R-20)
- **Status:** Mac loopback **passed** (2026-12-12). iPhone round trip **passed** (2026-12-13). Key storage used, handshake timing and the refusal checks on the device are **pending**.

## Method

- `LabTLS`: P-256 key in the Keychain, self-signed certificate from swift-certificates 1.22.0, `SecIdentity`, TLS 1.3 only, `sec_protocol_options_set_verify_block` accepting the peer only by SPKI pin. The server sets `peer_authentication_required`.
- `mblab tls selftest`: listener and client in one process on 127.0.0.1, four cases, then 20 timed handshakes.
- iPhone app (`Lab/Apps/Pairing`, scheme LabPairing): the same kit on the device, against `mblab tls server` on the Mac. The app scans a QR code that `mblab tls server` prints (Mac name, addresses, port, pin), creates a device identity if needed, and connects.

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

## iPhone result (partial, 2026-12-13)

| Check | Result |
|---|---|
| iPhone reaches the Mac over Wi-Fi (Local Network permission, 192.168.x address from the QR code) | **passed** |
| iPhone accepts the Mac only by the pin from the QR code | **passed** (the handshake went past the server-certificate check) |
| Mac requests the device certificate and refuses a connection without one | **passed**: an earlier attempt with no identity got TLS alert 116 "certificate required" |
| Full mutual TLS round trip with an identity created on the iPhone; Mac reads the device pin from the session | **passed**: `Client completed round trip, pin IxsbUqkJ…` |
| Which key storage that identity used (Secure Enclave or software) | pending |
| Median of 20 handshakes, per storage | pending |
| Allow-list: Mac started with `--allow <pin>` refuses the other identity | pending |
| iPad | pending |

Remaining steps (the app's log lines start with `[S1]`):

1. On the Mac: `mblab tls server`, then **Scan Mac QR and connect** in the app.
2. Note the `Identity created (…)` line, then **Measure 20 handshakes**.
3. Switch key storage, **Create identity**, **Connect once**, **Measure 20 handshakes**.
4. **Connect WITHOUT identity**: must be REFUSED.
5. Restart with `mblab tls server --allow <one identity's pin>`; scan again. That identity: ACCEPTED; the other: REFUSED.
6. Repeat 1–3 on the iPad.

## QR code findings (for the pairing UI in Phase 1)

- The first terminal rendering packed two module rows per line with "▀" and basic ANSI colours. In a terminal with extra line spacing that produced white stripes, and the theme turned black into grey. Fixed with 24-bit black/white and one module row per line drawn as background-coloured spaces. A PNG copy is saved every run as a fallback.
- Error correction L, a 2-module quiet zone and leaving out link-local addresses keep a typical link at 41×41 modules (41 lines in the terminal).
- `mblab tls qrtest` decodes the generated code with Core Image and checks it round-trips; malformed links are rejected by `PairingLink.parse`.
- The Mac app shows its pairing QR code in a window, not a terminal, so only the payload rules carry over (ADR-013).

## Decision

The approach in ADR-013 works on a real iPhone: self-signed P-256 identities, SPKI pins in both directions, and Mac-side identification of the device from the TLS session. Still open: whether ADR-013 keeps "Secure Enclave" for the device key. If the Secure Enclave run fails, the software Keychain key (this device only) is the fallback, as R-20 already allows.
