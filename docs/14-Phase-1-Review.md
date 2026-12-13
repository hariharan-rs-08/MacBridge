# 14. Phase 1 Exit Review

- **Date:** 2026-12-13
- **Verdict:** **Phase 1 complete in code and automated tests.** The checks
  that need real devices are in the [test guide](13-Test-Guide.md)
  (1.1–1.33) for the end-of-project test pass, as agreed (the build
  continues without review stops; defaults are in the
  [decision log](10-Risks-and-Decision-Log.md)).

## 14.1 Exit criteria ([document 8](08-Implementation-Roadmap.md#phase-1-foundation-and-secure-vertical-slice))

| Criterion | Status | Evidence |
|---|---|---|
| End-to-end pairing works on physical devices | **Automated on loopback; device run pending** | `BothAppsFlowTests` (both apps' models over TLS: scan, compare codes, approve, connect, relaunch, remove); test guide 1.8–1.17 |
| Unpaired and revoked clients are rejected; revocation closes an open session | **Met** | `SessionEndToEndTests` (unpaired, revoked while connected and afterwards), `MacAppFlowTests` (remove from the Mac) |
| Disconnect/reconnect works without app restart | **Met** | Mac restart, sleep/wake, pause/resume, heartbeat loss, relaunch from saved credentials |
| Protocol, pairing, state machine and security tests pass | **Met** | All packages in CI: protocol fixtures, 42 transitions, pairing coordinator, router, limits, store, redaction |
| On an untrusted network nothing answers on the bridge port | **Met in code; device check pending** | No listener exists until the network is trusted (`TrustedNetworkTests`); listener bound to the trusted interface; test guide 1.25 |
| A companion build one protocol version behind still connects | **Mechanism in place** | Only protocol v1 exists; `CompatibilityTests` replays companion 0.1.0's frames against the current agent on every run |

## 14.2 What Phase 1 built

| Area | Packages | Notes |
|---|---|---|
| Secure session | `BridgeTransport` (`BridgeTLS`), `AgentServer`, `CompanionSession` | Mutual TLS 1.3, pins both ways, pre-auth rules, heartbeats, goodbyes, revoke |
| Pairing | `AgentServer` (`PairingCoordinator`), `CompanionSession` (`PairingClient`) | One-time code, comparison code, approval, per-address limits |
| Persistence | `AgentStore`, `PersistentDeviceRegistry`, `KeychainPairedMacStore` | Signed versioned files, quarantine, schema fixtures; Keychain on the companion |
| Discovery and networks | `BridgeDiscovery`, `AgentHost` (trusted networks) | Bonjour; router fingerprints; listener bound to the trusted interface |
| Router | `AgentRuntime`, `OperationRouter` | Grants, locked screen, confirmation, rate limits, idempotency, deadlines, audit, streams |
| Session environment | `AgentHost` (`MacSessionEnvironment`) | Sleep, user switching, lock state (assume locked), App Nap |
| Apps | `AgentHost`, `CompanionHost`, both app targets | Mac menu-bar app (M1–M5, M7); iPhone/iPad app (I1–I8) |
| Agent-driven UI | `BridgeProtocol/UI`, `CompanionRenderer`, `AgentCatalog` | Renderer level 1 frozen (14 primitives); `ui.catalog` |
| Monitoring (from Phase 2) | `AgentMonitoring` | S6 readers for all groups, shared samplers, five monitoring widgets |
| Compatibility and support | `BridgeCore` (`Redactor`) | Update advice, compatibility fixtures, diagnostics export in both apps |

## 14.3 Found while building

| Finding | Change |
|---|---|
| Network.framework completes TCP and TLS together, so a key mismatch arrives while "connecting" | `Connecting → IdentityChanged` transition (4.6) |
| A deadline built on a task group waits for a handler that ignores cancellation | Deadline races without waiting (4.7) |
| "Forget this Mac" could see its own close as a lost connection | Callbacks of the closing connection are ignored first |
| macOS Local Network privacy hides Bonjour browse results from unsigned command-line processes | Tests connect through the service by name; browsing checked in the apps (5.1) |
| AirDrop and tunnel interfaces gave the pairing link 8 addresses on a normal Mac | Only usable addresses: 2 on the same Mac |
| A self-check that opened a pairing window trusted the network in the real store | The self-check is read-only; the stray file was removed |
| A newer agent's new actions would have broken an older companion's response decoding | Responses and events for unknown operations are accepted without a body (4.14) |

## 14.4 Carried into later phases

| Item | Where |
|---|---|
| Real-device checks (pairing, networks, sleep, user switching, VoiceOver, iPad) | Test guide, end of project |
| Loopback listener for USB pipes | Phase 7 (ADR-019 as built) |
| Catalog cache across app launches (`CompanionStore`) | Phase 4, with dashboards |
| `state.subscribe`, collections and picker options from the agent | Phase 3 (first users: audio outputs, processes) |
| Developer ID signing and notarization | Phase 8 |
