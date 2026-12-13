# 11. Reference: Lessons from PhoneBox

[PhoneBox](https://github.com/ersinkoc/phonebox) (MIT licence) turns a
phone into a desk panel for a computer. It has a .NET desktop agent for
Windows, Linux and macOS, an Android app, and an experimental SwiftUI
iOS companion ([`ios/PhoneBox`](https://github.com/ersinkoc/phonebox/tree/main/ios/PhoneBox)).
It overlaps MacBridge in scope (system stats, control deck, developer
sessions, automation, Home Assistant) and has already solved several of
our open questions on real hardware.

This document records what we take from it. It is a design reference
only. If code is ever copied, the MIT licence notice must be kept.

Reviewed: the iOS app (pairing, pinning, USB link, failover, Keychain
storage) and the agent's pairing, iOS USB bridge, request policy, and
macOS metrics and media code, December 2026.

## 11.1 How PhoneBox works (relevant parts)

| Area | PhoneBox approach |
|---|---|
| Panel | One web panel (HTML/JS), shipped in the Android app and copied into the iOS app, shown in `WKWebView`; native code proxies `/agent/*` fetches |
| Pairing | Settings page shows a QR link: computer name, private-range addresses, port, SHA-256 of the agent's self-signed certificate, and a one-time code. Code: 128 random bits, 5 minutes, single use, dropped after 10 wrong tries. Data is in the URL fragment so a browser never sends it to a server |
| Claim | iOS connects with a URLSession pinned to the certificate hash (no system-trust fallback), posts the code to `/api/pair/claim`, re-checks the fingerprint in the answer, stores name, addresses, port, fingerprint and token in the Keychain (`AfterFirstUnlockThisDeviceOnly`) |
| Check code | First 8 hex characters of the certificate fingerprint, shown on both screens |
| Credential | One Wi-Fi token for the agent, sent as `Authorization: Bearer`; the device ID header is only for grouping phones |
| Transport | HTTPS requests; Android has a live stream, iOS polls `/agent/api/state` |
| USB (iOS) | usbmuxd, inverted: the app listens on `127.0.0.1:8765`, the agent dials in, answers `HMAC-SHA256(token, nonce)`, then the app's TLS runs end to end to the agent's Wi-Fi port through the pipe. 12 pipes because URLSession opens several connections. Confirmed on an iPhone 16e with a macOS agent |
| Failover | Probe other paired computers only after 30 s without answers; back off 4 → 60 s; check the user's choice every 15 s; never resend a request |
| Request policy | Each port serves one API surface: localhost settings page (Host check against DNS rebinding, same-origin), USB tunnel, Wi-Fi port (TLS + token) |
| macOS media | Private MediaRemote framework, in a helper dylib loaded into Apple-signed `/usr/bin/perl`, because since macOS 15.4 only platform binaries keep MediaRemote access |
| macOS sensors | Temperatures from undocumented SMC keys (Apple silicon, macOS 14+); GPU from `ioreg` IOAccelerator; keystrokes via `osascript` System Events (Accessibility) |
| Testing | `PhoneBoxKit`: a small Swift package with the parsing, handshake and failover rules, tested with `swift test` without Xcode; CI builds the simulator app from an XcodeGen `project.yml` |

## 11.2 Adopt

| Practice | Where in MacBridge |
|---|---|
| QR payload with fingerprint + one-time code; 128 bits, 5 min, single use, 10-failure cap | ADR-013, FR-03 |
| Pinned self-signed identity with no system-trust fallback | 6.5 |
| Re-check the identity in the claim answer before storing anything | ADR-013 |
| Keychain `AfterFirstUnlockThisDeviceOnly` for credentials | 6.10 |
| Address allowlist for hosts in a pairing payload | FR-02 |
| URL fragment for a web pairing link, so it never reaches a server | ADR-013 |
| USB over usbmuxd with inverted direction, nonce handshake, TLS end to end, local splice port | ADR-016, 7.4 |
| Read handshake lines one byte at a time so no TLS bytes are lost | 7.4 |
| Filter usbmuxd devices to `ConnectionType` USB | 7.4 |
| Never resend a request on failover or pipe exhaustion | 4.7, 7.7 |
| Failover thresholds (30 s, 4 → 60 s, 15 s) as a pure, clock-injected policy | 7.7 |
| Pure-logic Swift package tested with `swift test` | 3.4, 9.1 |
| XcodeGen `project.yml`, generated project not committed | 3.3 |
| One API surface per listener | 6.3, 6.9 |
| Clear, specific error text for each pairing failure | 4.12 |

## 11.3 Adapt

| PhoneBox | Problem for us | MacBridge |
|---|---|---|
| One shared Wi-Fi token for all phones | Can't revoke one phone; a token copied from one phone works from anywhere | Per-device key pairs and certificates, mutual TLS (ADR-013) |
| Pin = hash of the certificate | Renewing the certificate forces every phone to pair again | Pin = hash of the public key (SPKI), plus overlap rotation (6.10) |
| Check code = 8 hex characters (32 bits) of the agent fingerprint | Only checks the agent's key, and 32 bits can be brute-forced with effort | 6-digit comparison code over both keys and the code, confirmed with Mac-side approval |
| The one-time code alone completes pairing | Anyone who sees or photographs the QR in time can pair first | Mac user approves each device |
| HTTP request/response, iOS polling | Slower updates, more battery | One framed session with an event stream (ADR-014) |
| 12-pipe USB pool for URLSession | Many sockets to manage | One long-lived session, 2 pipes |
| USB key = the Wi-Fi token | Ties USB to the shared token | Separate per-device `usbLinkKey` |
| Device ID in `UserDefaults`, not tied to a key | Can be spoofed; only for grouping | Device identity is the certificate key |
| Single webhook token in config | One secret for all hooks | Per-webhook secret and HMAC request signatures (6.9) |
| Web panel in `WKWebView` | Not native; needs a JS bridge and proxy rules | Native renderer for agent-defined widgets (ADR-020): like the panel, features change without an iOS build, but with no web content or scripts |

## 11.4 Avoid

| PhoneBox approach | Why we avoid it | MacBridge |
|---|---|---|
| MediaRemote through `/usr/bin/perl` | Private framework plus a workaround for an OS restriction; can break in any macOS update | ADR-017: CoreAudio, media keys, per-app Apple Events |
| SMC temperature keys in the default path | Undocumented keys; differ by chip and macOS version | ADR-018: experimental, off by default |
| `ioreg` text parsing for GPU | Undocumented output format | Experimental adapter via IOKit properties, off by default |
| Localhost HTTP settings page | Needs DNS-rebinding and CSRF defences | Native settings windows; no local HTTP surface |
| Unsigned agent builds | Gatekeeper warnings, no update trust | Developer ID, notarization, signed updates |

## 11.5 Open questions PhoneBox answered

- **Can a distributable Mac app talk to an iOS app over USB without private frameworks?** Yes, through usbmuxd from a non-sandboxed app. This moves ADR-005 from "feasibility pending" to an accepted method (ADR-016).
- **Does it need a helper or extra install?** No. usbmuxd is built into macOS and can be spoken directly.
- **What happens when the app is suspended?** The loopback listener stops; the link is foreground only. Fallback to Wi-Fi works.
- **Does pinned self-signed TLS work with iOS's App Transport Security?** Yes, with no ATS exception, by handling the server-trust challenge.
