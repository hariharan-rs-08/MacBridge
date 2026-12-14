# S2: Mac key storage

> Now part of the MacBridgeLab package, see [`Lab/README.md`](../README.md). Commands written `mblab …` run the lab tool: `xcrun swift run --package-path Lab mblab …` from the repository root. Names were updated when the spikes were merged; the findings are as recorded.

- **Question:** Can the agent keep its TLS key in the data-protection Keychain with "this device only" (so Migration Assistant and backups don't copy it), or in the Mac's Secure Enclave, and use it as its TLS identity? How fast is signing compared with the file Keychain? (docs 6.10, R-29)
- **Status:** **Passed** for a development-signed app (2026-12-13). The Developer ID variant is **pending** the signing-team decision.

## Method

- `LabTLS.IdentityFactory` gained a `keychain:` option (`.file` or `.dataProtection`). With data protection every query carries `kSecUseDataProtectionKeychain`, items are `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, and the identity is matched by certificate bytes. S1's default is unchanged (its self-test still passes).
- `LabKeyStorage`: a macOS app, automatic signing with an Apple Development certificate, hardened runtime, entitlement `keychain-access-groups = $(AppIdentifierPrefix)$(PRODUCT_BUNDLE_IDENTIFIER)`. The provisioning profile is embedded; the signature carries `com.apple.application-identifier`.
- `open LabKeyStorage.app --args --autorun --quit` runs all checks and writes `~/Library/Application Support/MacBridgeLab/s2-result.txt`.

## Results (MacBook, Apple silicon, macOS 26.7.3)

| Check | file / software | data protection / software | data protection / Secure Enclave |
|---|---|---|---|
| Key and identity created | yes (638 ms) | yes (10 ms) | yes (54 ms) |
| Stored accessibility | none (file Keychain) | `cku` = after first unlock, this device only | `dk` reported; the key itself never leaves the Secure Enclave |
| ECDSA signature, median of 20 | 66.2 ms | **0.1 ms** | **4.5 ms** |
| TLS loopback as server, 10 handshakes, client = data-protection software key | – (S1: median 117 ms) | **10/10, median 3.5 ms**; server read the client pin | **10/10, median 7.0 ms**; server read the client pin |

| Other check | Result |
|---|---|
| `IOPlatformUUID` readable (for the hardware binding in 6.10) | pass |
| Data-protection key still there after quitting and relaunching the app | pass |

## Findings

1. **The data-protection Keychain works for a signed Mac app.** It needs the keychain-access-groups entitlement and therefore a provisioning profile; Xcode's automatic signing creates one.
2. **The agent key can live in the Mac's Secure Enclave** and serve as the TLS server identity. A Secure Enclave key can't be exported or copied, which is stronger than "this device only".
3. **Much faster.** The file Keychain made every handshake slow (one signature about 66 ms, handshake about 117 ms); the data-protection Keychain brings the handshake to about 3.5 ms (Secure Enclave about 7 ms).
4. `kSecAttrAccessible` for the Secure Enclave key reads back as `dk`; the protection that matters there is the Secure Enclave itself, so this is noted, not a concern.

## Recommendation for 6.10 and Phase 1

- Agent key: **Secure Enclave key in the data-protection Keychain**, falling back to a data-protection software key (this device only) where there is no Secure Enclave (Intel Macs without a T2 chip).
- Keep the `IOPlatformUUID` binding as the second check.
- Never use the file Keychain for MacBridge keys.

## Still to do

- Repeat with a **Developer ID**-signed build once the signing team is chosen. Developer ID apps need a Developer ID provisioning profile to carry this entitlement; that is the open part of R-29.
- Migration Assistant behaviour is taken from Apple's documented "this device only" rule; testing it needs a second Mac.
