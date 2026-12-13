# 12. Phase 0 Exit Review

- **Date:** 2026-12-13
- **Verdict:** **Phase 0 complete, with four items carried into Phase 1.** None of them blocks the start of Phase 1; each blocks one specific later step, named below.

## 12.1 Exit criteria ([document 8](08-Implementation-Roadmap.md#phase-0-product-and-technical-validation))

| Criterion | Status | Evidence |
|---|---|---|
| ADR-013, ADR-014, ADR-015 accepted | **Met** | ADR-015 accepted with macOS 15 / iOS 18 |
| Mutual TLS spike works on a physical iPhone | **Met** | S1: round trip over Wi-Fi after a QR scan; Mac reads the device pin; unauthenticated device refused |
| S2–S5 each have a result or a written fallback | **Met** | S2 passed; S3 passed on home Wi-Fi; S4 tool works; S5 built and run on an iPhone. Fallbacks written for each |
| Primitive list frozen | **Open** (carried) | Proposal in [S5 result](../Spikes/S5-Renderer/RESULT.md); waiting for the product decision |
| CI green | **Met** | Dependency check, all package tests, Mac and iOS builds on every push |
| UX flows reviewed | **Open** (carried) | Draft in [ux/phase-0-flows.md](ux/phase-0-flows.md) |
| No unresolved blocker in the Wi-Fi architecture | **Met** | No blocker found; the issues found were fixed (12.3) |

## 12.2 Spike results

| Spike | Question | Result | Record |
|---|---|---|---|
| S1 Mutual TLS | Self-signed P-256 identities and SPKI pins both ways with Network.framework, on a real iPhone? | **Yes.** Loopback all cases; iPhone round trip over Wi-Fi by QR scan. Secure Enclave key on the iPhone and the allow-list check still to run | [RESULT](../Spikes/S1-MutualTLS/RESULT.md) |
| S2 Mac key storage | Data-protection Keychain, this device only, Secure Enclave? | **Yes**, in a signed app. Secure Enclave key works as the TLS identity; handshake 117 ms → 3.5 ms (7 ms with the Secure Enclave). Developer ID build pending the signing team | [RESULT](../Spikes/S2-MacKeyStorage/RESULT.md) |
| S3 Network fingerprint | Recognise a network by its router without Location permission? | **Yes** on home Wi-Fi: stable, matches `arp`, about 1 ms. Other networks pending | [RESULT](../Spikes/S3-NetworkFingerprint/RESULT.md) |
| S4 Session state | Active user, lock and sleep signals? | Tool reads the state; the lock/sleep/user-switch runs are pending. Fallback: assume locked when unknown | [RESULT](../Spikes/S4-SessionState/RESULT.md) |
| S5 Renderer level 1 | Agent-defined widgets drawn natively and safely? | **Yes**: simulators and a real iPhone; bad and newer definitions handled; actions sent. VoiceOver, largest text and iPad pending | [RESULT](../Spikes/S5-Renderer/RESULT.md) |
| S6 Metric APIs | Correct figures at an acceptable cost? | **Yes**: matches `top`, `vm_stat`, `netstat`, `df`, `pmset`; about 98% agreement with Activity Monitor; 0.145% of one core | [RESULT](../Spikes/S6-Metrics/RESULT.md) |
| S7 Media | Media keys, CoreAudio volume, Apple Events | **Not run.** Moved to the start of Phase 3, where media control is built (ADR-017 stands) | – |

## 12.3 What Phase 0 changed in the design

| Finding | Where | Change |
|---|---|---|
| A TLS 1.3 client reports `ready` before the server checks its certificate | S1 | Authenticated only after the first response (already in 4.6; made explicit in ADR-013) |
| Label queries return the wrong identity, and certificate labels don't stick in the file Keychain | S1, `BridgeSecurity` | Identities found through key tag → public-key hash → certificate (ADR-013) |
| File Keychain signing takes about 60 ms; the data-protection Keychain about 0.1 ms; the Secure Enclave works as TLS identity | S2 | Agent key: Secure Enclave first, data-protection software key otherwise; never the file Keychain (6.10, R-29 lowered) |
| `NET_RT_IFLIST2` network counters come back truncated to 32 bits on macOS 26 | S6 | Interface MIB (`IFMIB_IFDATA`) instead (4.8, R-19) |
| Disk capacity "for important usage" costs about 20 ms per read | S6 | Slow schedule only (4.8) |
| Interface type must come from one source, and the IPv6 default route can be a tunnel | S3 | Fingerprint rules in the S3 result; tunnels excluded (ADR-019) |
| A malformed widget must not take down the catalog; deep JSON must be refused before decoding | S5 | Per-widget decoding and raw-nesting check (to be promoted with the renderer) |
| Rapid toggles send every change | S5 | Coalesce control changes; show the agent-confirmed state |
| Pairing needs two answers but a request gets one response | `BridgeProtocol` | New `pair.result` request (4.3, 5.2, ADR-013) |
| An unauthenticated peer could make the agent buffer a 1 MiB frame | `BridgeTransport` | Per-connection framer limit starts at 4 KiB, raised after `session.hello` (4.2) |
| A crafted QR code could crash the companion (`URLComponents` trap) | `BridgeSecurity` | Fragment form re-parsed safely; regression test |
| `inet_pton` accepts `192.168.001.1` (octal ambiguity) | `BridgeSecurity` | Leading zeros refused (FR-02) |
| `Clock` clashes with Swift's own protocol | `BridgeCore` | Renamed `BridgeClock` (4.4) |

## 12.4 Built ahead of plan

Phase 0 also delivered the four shared packages planned for Phase 1,
all tested and green in CI:

| Package | Contents |
|---|---|
| `BridgeProtocol` | Envelope, two-step decode, v1 messages, error codes, 25 fixtures |
| `BridgeTransport` | Framing with the pre-auth limit, `NWFramedConnection` (TLS wiring still to do) |
| `BridgeCore` | Connection state machine (41 transition tests), backoff, multi-Mac failover, `BridgeClock` |
| `BridgeSecurity` | SPKI pins, self-signed certificates, Keychain identity store, comparison code, pairing code and link, address policy |

## 12.5 Carried into Phase 1

| Item | Waiting on | Blocks |
|---|---|---|
| Freeze renderer level 1 (14 primitives proposed; `list` and `picker` need binding design) | **Product decision** | Promoting the renderer into `CompanionRenderer`, and the first widget in the real app |
| Review the UX flows (5 open questions) | **Product review** | Building the pairing and status screens in the real apps |
| S1 on device: Secure Enclave key, refusal and allow-list checks | **Device run** | Nothing (fallback: software key, this device only); decides the companion's default key storage |
| S3 other networks, S4 lock/sleep/user switch, S5 accessibility and iPad | **Device runs** | Trusted networks (S3) and session environment (S4) in the agent; accessibility sign-off (S5) |
| Signing team for Developer ID; iOS install channel | **Product decisions** | Developer ID check of S2; beta distribution |

## 12.6 Phase 1 plan from here

Order, given what is built and what is still waiting:

1. **Agent and companion session code** (no UI decisions needed): TLS options with SPKI pinning in `BridgeTransport` (from S1), the agent's listener and session handling (`AgentServer`: pairing claim and result, `session.hello`, heartbeats, goodbye, device registry), the companion's session driver around `ConnectionMachine`. Tested end to end with both sides in one test process.
2. **Real apps, minimal UI**: pairing window and approval in the Mac app, scanner and comparison code in the iPhone app, once the UX flows are reviewed.
3. **First widget**: CPU from the agent through the renderer, once the primitive list is frozen.
4. **Agent environment**: trusted networks and session environment, using the S3 and S4 results.
