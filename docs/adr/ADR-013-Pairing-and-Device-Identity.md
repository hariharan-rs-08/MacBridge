# ADR-013: Pairing and Device Identity

- **Status:** Accepted
- **Date:** 2026-12-10
- **Refines:** ADR-007 (TLS-protected authenticated sessions)

## Context

The companion must trust exactly one Mac, and the Mac must know exactly
which companion is calling, without a cloud service or a certificate
authority. Revision 1 left the cryptographic design open, but the first
milestone depends on it.

PhoneBox (document 11) solves the first half well: a QR code carries
the agent's certificate fingerprint and a one-time code, and the phone
pins that certificate. Its second half is a single shared bearer token
for all phones, which can't be revoked per device and can be replayed
from anywhere if copied.

## Constraints

- No custom cryptography; use TLS 1.3 and platform primitives (CryptoKit, Security, Network.framework).
- No long-lived secret in the QR code.
- A person at the Mac must approve every new device.
- Revoking one device must not affect others.
- Must work over Wi-Fi and USB with the same identities.

## Options considered

1. **Shared bearer token after QR claim** (PhoneBox). Simple, but no per-device revocation and replayable if leaked.
2. **Per-device bearer token after QR claim.** Fixes revocation; a token is still a copyable secret sent on every connection.
3. **TLS pre-shared key derived from a pairing code** (Apple's TicTacToe sample). No certificates, but PSK suites are a less common path in Network.framework and give no long-term per-device public identity.
4. **Per-device key pairs with mutual TLS, agent key pinned from the QR, Mac-side approval with a comparison code.** No bearer secrets; revocation is deleting one public key.

## Decision

Option 4.

### Identities

- **Agent:** a P-256 key in the Mac's data-protection Keychain (this device only, not exportable, bound to the Mac's hardware UUID; 6.10) and a self-signed X.509 certificate created with `swift-certificates`. `agentID` is a random UUID created at first launch.
- **Device:** a P-256 key created on the iPhone/iPad when pairing starts, stored with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (Secure Enclave if the Phase 0 spike shows TLS client auth works with it), and a self-signed certificate for it.
- **Pins:** both sides identify the other by SHA-256 of the SubjectPublicKeyInfo (SPKI), base64url. Certificates can be renewed without re-pairing.

### QR payload

```text
macbridge://pair?v=1&n=<Mac name>&a=<agentID>&fp=<agent SPKI SHA-256>&h=<host1,host2>&p=<port>&c=<one-time code>
```

- `c`: 128 random bits, base64url; single use; expires after 5 minutes; dropped after 10 wrong attempts; a new pairing invalidates the previous code.
- `h`: only private, link-local and user-VPN addresses (FR-02); at most 8.
- `n`: control characters removed, at most 64 characters.
- If a web link form is ever used, the fields go in the URL fragment (`#…`), which browsers never send to a server.

### Flow

1. The Mac user chooses "Pair a device"; the agent shows the QR code and waits. `pair.claim` is accepted only while the code is on screen, and pairing marks the current network as trusted ([ADR-019](ADR-019-Trusted-Networks.md)).
2. The companion scans it and creates its key and certificate.
3. The companion opens TLS to a host from `h`, presenting its new certificate and accepting the server only if its SPKI equals `fp`.
4. It sends `pair.claim {code, deviceName, platform, model}`. The device public key is taken from the TLS session, never from the body, so the claim proves the device holds the key.
5. The agent checks the code and computes the comparison code:
   `SAS = first 4 bytes of HMAC-SHA256(key: code, "MacBridge-SAS-v1" ‖ agentSPKI ‖ deviceSPKI)` as a big-endian integer, mod 1,000,000, shown as 6 digits.
   Exact inputs (`BridgeSecurity.ComparisonCode`): `code` is the one-time code's 16 raw bytes (not its text); `agentSPKI` and `deviceSPKI` are the 32-byte SHA-256 digests behind each pin; the label is the 16 ASCII bytes `MacBridge-SAS-v1`. Leading zeros are kept (`003655`). Test vectors were computed independently with Python's `hmac` module.
6. The Mac shows the device name, platform, model and SAS; the companion shows the same SAS.
7. The user approves on the Mac within 2 minutes.
8. The agent stores the device record (`deviceID`, SPKI, name, platform, pairedAt, grants = `system.metrics.read`, `usbLinkKey`) and answers the companion's waiting `pair.result` request with `PairResult {agentID, deviceID, grants, usbLinkKey}`. (`pair.claim` itself is answered at step 6 with `PairPending {comparisonCode}`, because each request gets exactly one response.)
9. The companion stores the agent pin, `deviceID` and `usbLinkKey` in the Keychain, then opens a normal session.

The answer is only accepted on the same pinned connection, so it can't
come from another Mac.

### Sessions

- The agent's listener requires a client certificate. Its verify block accepts any well-formed certificate and records the SPKI.
- The session layer looks up the SPKI. Unknown devices may only send `pair.claim`, and only while a pairing code is on screen; revoked devices get `auth.device_revoked` and the session closes.
- The companion's verify block accepts the server only if the SPKI matches the stored pin. On a mismatch the companion enters `IdentityChanged` (4.6): a full-screen warning that offers only a new pairing.

### Revocation and forgetting

- Revoking on the Mac marks the record revoked, closes the device's sessions with `goodbye(revoked)`, deletes its `usbLinkKey`, and disables automations it owns.
- "Forget this Mac" on the companion sends `device.forget` if connected (best effort) and deletes local Keychain items.

## Consequences

- No bearer secrets exist, so there is nothing to steal from traffic or logs and replay elsewhere.
- Each device is revocable on its own and visible by name in the Mac's device list.
- Someone who photographs the QR code and claims first is visible on the Mac as an unexpected device with a SAS that doesn't match the user's phone; the user rejects it.
- Another app registering the `macbridge://` scheme could receive a QR link opened from the system camera. It gains only what the QR shows, and is stopped at step 7 the same way. The in-app scanner avoids this entirely.
- Needs `swift-certificates` (Apple, open source) on both platforms for certificate creation.
- Secure Enclave use depends on the Phase 0 spike (risk R-20).

## Phase 0 evidence

Spike S1 ([`Spikes/S1-MutualTLS/RESULT.md`](../../Spikes/S1-MutualTLS/RESULT.md)):

- Mac loopback (2026-12-12) and a real iPhone over Wi-Fi (2026-12-13): mutual TLS 1.3 with self-signed P-256 certificates and SPKI pins in both directions works with Network.framework. The Mac identifies the device from the TLS session.
- Pending: whether the device key can live in the Secure Enclave (R-20), and handshake timings.
- Implementation notes for `BridgeSecurity`:
  - Pair the certificate with its key explicitly (`SecIdentityCreateWithCertificate` on macOS; on iOS, match certificate bytes). A label query can return an unrelated identity.
  - Find a stored identity through its key: private key by application tag, then the certificate whose `kSecAttrPublicKeyHash` equals the key's `kSecAttrApplicationLabel`. Certificate labels don't stick in the file Keychain, so label-based lookups and deletes failed (found while building `BridgeSecurity`).
  - Treat a connection as authenticated only after the first response, because a TLS 1.3 client reports `ready` before the server has checked its certificate.

## Security and privacy

- The QR code is short-lived and single use; it contains no long-lived secret.
- The comparison code binds the approval to both keys, so approving the wrong device requires the user to ignore a mismatch.
- Private keys never leave the device that created them and are excluded from backups.
