# 9. Testing and Quality Strategy

## 9.1 Test pyramid

### Unit tests (`swift test`, no simulator or device)

- Framing: length prefix, partial frames, frames split across reads, size limits.
- Envelope encoding/decoding against version fixtures; unknown fields and operations.
- Protocol version negotiation.
- Pairing payload parsing (QR link forms, address allowlist, code format), comparison code.
- Authorization policy for every operation and principal.
- Idempotency cache, including agent `instanceID` change.
- Connection state machine: table-driven, one test per transition in 4.6.
- Backoff and multi-Mac failover policy with a fixed clock (as PhoneBox's `FailoverTests`).
- USB handshake line parsing and HMAC check.
- usbmuxd message encoding and plist result parsing.
- Sampling coalescing and per-group rate selection.
- Counter deltas and 64-bit wrap handling.
- Dashboard configuration validation and migrations.
- Automation owner-grant evaluation and limits.
- Webhook signature, timestamp window and replay cache.
- Error mapping.
- Network fingerprint and trust decisions.
- UI definition decoding, limits, fallbacks and binding resolution per renderer level.
- Agent store migrations from every earlier schema; `devices.json` signature check.
- Version compatibility: every supported companion version against the current agent.

### Integration tests

- Agent listener and companion client over loopback with real TLS.
- Bonjour discovery on a test network.
- TLS identity: wrong agent key, unknown client cert, revoked device.
- Pairing, approval, rejection and revocation.
- Metrics adapters on the CI Mac (shape and availability only, not values).
- Command routing and audit entries.
- Reconnection, re-subscription and idempotent retry.
- USB splice with a fake usbmuxd socket.
- Listener opens on a trusted network and closes on an untrusted one.
- Fast user switching: the inactive user's agent releases port 47800 and stops USB.
- Dashboard save conflicts between two companions.

### End-to-end tests (physical devices, before each release)

- First launch, Local Network prompt and pairing.
- Live dashboard updates.
- Launch an approved application; denied capability path.
- Disconnect and reconnect; agent restart; Mac sleep and wake.
- Device revocation while connected.
- USB connect, cable pull, fallback to Wi-Fi.
- Mac moved to an untrusted network, then "Share on this network".
- Agent identity changed (reinstall on a new Mac) shows the identity-changed screen.

## 9.2 Test doubles

`BridgeTestSupport` provides protocol-based fakes for:

- Transport and framed connection.
- Agent discovery.
- Metrics provider.
- Application launcher, audio, media keys.
- Authorization policy.
- Clock and scheduler.
- Persistence and Keychain.
- usbmuxd socket.
- Network path and router fingerprint.
- Session environment (active user, locked screen, sleep).
- Notification delivery.
- A simulated agent that speaks the real protocol, for companion UI work without a Mac agent running.

Tests must not depend on live CPU load, real network interfaces or other
nondeterministic system state when a fake works.

## 9.3 Performance tests

Measure, against the targets in [1.8](01-Product-Concept.md#18-success-measures):

- Agent idle CPU and memory.
- CPU overhead per sampling profile, with 1 and with 4 companions.
- Frame encode/decode throughput.
- Companion rendering during high-frequency updates.
- Network bytes per minute per profile.
- Reconnection latency (Wi-Fi drop, transport switch).
- Dashboard scrolling and layout performance.

Use Instruments on macOS and iOS, with signposts around sampling,
encoding and rendering. Record baselines before optimizing.

## 9.4 Reliability tests

- Wi-Fi loss and restoration.
- Mac sleep and wake.
- Agent restart (pending command must show "outcome unknown", not run twice).
- Companion foreground/background transitions.
- USB cable pulled mid-request.
- Malformed and oversized frames.
- Slow client (event lane drops old samples; control lane limit closes session).
- Duplicate idempotency keys.
- Stale session and revoked credential.
- 8 concurrent companions; the 9th is refused.
- App Nap: sampling intervals stay within 10% of target with the Mac app hidden for 1 hour.

## 9.5 Accessibility and UX quality

- VoiceOver labels and actions on every widget.
- Dynamic Type, including the largest accessibility sizes.
- Contrast and reduced motion.
- Keyboard navigation on iPad.
- Clear stale-data, offline and permission states.
- Confirmation for high-impact actions.
- No status communicated by color alone.

## 9.6 Security tests

- Fuzz the framer and envelope decoder (malformed, truncated, oversized, deeply nested JSON).
- Negative authorization test for every operation in 4.3.
- Pre-auth session: anything except `pair.claim` and `session.hello` closes the session.
- Pairing: reused code, expired code, 10 wrong codes, wrong fingerprint, comparison mismatch, rejection, approval timeout.
- Replay and duplicate-request tests.
- Revocation: open session closed, new session refused, owned automations disabled.
- USB: unauthenticated local connection never receives a pipe.
- Webhook: bad signature, stale timestamp, replayed signature, oversized body, LAN binding off by default.
- On an untrusted network the bridge port doesn't answer.
- `pair.claim` outside a pairing window is refused.
- `git` against a repository with a hostile config runs no program.
- An edited `devices.json` is rejected.
- UI definitions: oversized, too deep, unknown primitive, bound to an unlisted operation.
- USB splice: a second local connection is refused.
- Secret scanning (source, build products, logs from test runs).
- Dependency review.

## 9.7 Continuous integration

- macOS runner: `swift test` for every package, XcodeGen, simulator build of the iOS app, Mac app build.
- Package-dependency check (3.4 rules), reading `Package.swift` and source `import` lines; third-party allowlist.
- Protocol fixture check: a change to wire models without new fixtures fails.
- Release workflow: archive, sign, notarize, staple, produce the Sparkle appcast.

## 9.8 Definition of done

A feature is complete only when:

1. Domain behavior is documented.
2. Permission requirements and API tier (ADR-018) are defined.
3. Error states are mapped to wire codes and presentation.
4. Unit and relevant integration tests pass.
5. UI supports accessibility.
6. Logging is structured and redacted.
7. Performance impact is measured where relevant.
8. Documentation and protocol fixtures are updated.
