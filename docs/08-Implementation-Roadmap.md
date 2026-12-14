# 8. Phased Implementation Roadmap

## Delivery philosophy

Build thin vertical slices that prove the architecture before adding
breadth. Each phase produces a demonstrable build, automated tests, and
updated documentation. Phases 5 to 7 can run in parallel once Phase 3
is done.

## Phase 0: product and technical validation

Deliverables:

- Accept ADR-015: minimum OS versions, distribution outside the App Store, in-process agent. **Done 2026-12-12:** macOS 15 / iOS 18.
- Choose the iOS signing and install channel, and who renews builds (10.3).
- Accept ADR-013 (pairing) and ADR-014 (wire protocol); both are drafted.
- Spike: mutual TLS with Network.framework on both sides, using a P-256 identity generated on the iPhone (Keychain; Secure Enclave if TLS client auth supports it). **In progress:** Mac loopback and an iPhone round trip passed; Secure Enclave and refusal checks pending (`Spikes/S1-MutualTLS/RESULT.md`).
- Spike: metric APIs (Mach, sysctl, IOKit) on Apple silicon and one Intel Mac. **Passed on Apple silicon** (`Spikes/S6-Metrics/RESULT.md`): figures match `top`, `vm_stat`, `netstat`, `df` and `pmset`; Balanced sampling costs 0.145% of one core; about 98% agreement with Activity Monitor side by side; Intel pending.
- Spike: media keys with Accessibility, and Apple Events to Music and Spotify (ADR-017).
- Spike: data-protection Keychain, "this device only", in the Developer ID Mac app (R-29). **Passed for a development-signed app:** data-protection and Secure Enclave keys work as the TLS identity; Developer ID build pending (`Spikes/S2-MacKeyStorage/RESULT.md`).
- Spike: router fingerprint on Wi-Fi, Ethernet, iPhone Personal Hotspot, mesh Wi-Fi and IPv6-only networks (ADR-019).
- Spike: active-user and locked-screen detection (4.17).
- Spike: renderer level 1 drawing one agent-defined widget from JSON (ADR-020).
- UX flows for first launch, pairing approval and permission prompts. **Drafted** for review: [ux/phase-0-flows.md](ux/phase-0-flows.md).

**Phase 0 status:** complete with four items carried into Phase 1; see the [Phase 0 review](12-Phase-0-Review.md).
- Set up the repository: XcodeGen `project.yml`, package skeletons, CI (`swift test` + simulator build), package-dependency check. **Done 2026-12-12** (see the README).

Exit criteria:

- ADR-013, ADR-014, ADR-015 accepted.
- Mutual TLS spike works on a physical iPhone.
- Keychain, fingerprint and renderer spikes have a result, or a recorded fallback.
- No unresolved blocker in the Wi-Fi architecture.
- Capability and permission model approved.

## Phase 1: foundation and secure vertical slice

**Status (13 Dec 2026): complete** in code and automated tests; device
checks are in the test guide. See the [Phase 1 review](14-Phase-1-Review.md).

Build:

- `BridgeProtocol`, `BridgeCore`, `BridgeSecurity`, `BridgeTransport`, `BridgeDiscovery`, `BridgeTestSupport`. **`BridgeProtocol` done** (envelope, two-step decode, v1 messages, error codes, fixtures). **Framing done** in `BridgeTransport` (`FrameDecoder`, `BridgeFramer` with the pre-auth limit, `NWFramedConnection`). **`BridgeCore` done** (state machine, backoff, failover, `BridgeClock`; `ManualClock` in `BridgeTestSupport`). **`BridgeSecurity` done** (SPKI pins, self-signed certificates, Keychain identity store with Secure Enclave fallback, comparison code, pairing code and link, address policy).
- Menu-bar Mac app with agent lifecycle and login item.
- Bonjour publication and discovery.
- QR pairing with Mac-side approval and comparison code.
- Mutual TLS session, `session.hello`, heartbeats, goodbye.
- Connection state machine (4.6) and reconnect policy.
- Simulated metrics provider.
- iOS dashboard with connection state and one live metric.
- Trusted-device list with revoke on the Mac.
- `AgentRuntime` and handler registration in the Mac app (3.4).
- Trusted networks (ADR-019) and the pairing-window rule.
- Session environment: active user, goodbye before sleep, App Nap prevention (4.17).
- Hardware-bound agent identity and the `IdentityChanged` screen.
- Renderer level 1, `ui.catalog`, and the catalog entry for the first metric widget (ADR-020).
- Version-compatibility rules (4.16) and protocol fixtures.
- Agent store with schema versions, atomic writes and signed `devices.json` (4.15).
- Diagnostics export in both apps.

Exit criteria:

- End-to-end pairing works on physical devices.
- Unpaired and revoked clients are rejected; revocation closes an open session.
- Disconnect/reconnect works without app restart.
- Protocol, pairing, state machine and security tests pass.
- On an untrusted network nothing answers on the bridge port.
- A companion build one protocol version behind still connects (fixture test).

## Phase 2: system monitoring

**Status (13 Dec 2026): complete** in code and automated tests:

- Adapters (`AgentMonitoring`, from S6): CPU total/user/system and per
  core; memory (used, app, wired, compressed, swap, pressure); disk
  capacity (slow schedule) and I/O; network totals and per interface
  (64-bit interface MIB); battery and charging (unsupported on desktops);
  thermal state.
- `MetricsHub`: one sampler per group at the fastest requested profile,
  stopped when unused; newest-only merged snapshots per subscriber;
  signposts per sample.
- Sessions close a client whose pending sends pass 256 (control lane).
- Widgets: CPU, memory, network, disk, battery; freshness by the agent
  clock.
- Tests: hub timing on `ManualClock`, real readers, the Balanced-profile
  CPU cost (under 2% of one core; S6 measured 0.145%), subscriptions
  resuming within 5 s after a Mac restart, cancel stops the sampler,
  missing grant refused. Device comparison with Activity Monitor: test
  guide 2.1.

Build:

- CPU, memory, disk and network adapters (public APIs, 64-bit counters).
- Battery and thermal state.
- Availability handling per Mac model and OS version.
- Shared samplers, sampling profiles and event-lane backpressure.
- Metric widgets in the agent catalog, drawn by the renderer's `value`, `gauge` and `chart` primitives (Swift Charts).
- Freshness and stale-data indicators using the agent clock offset.
- Performance instrumentation (signposts).

Exit criteria:

- Metrics match the documented semantics of their APIs.
- No unbounded buffering; slow-client test passes.
- Agent overhead meets the targets in 1.8.

## Phase 3: control deck and application actions

**Status (13 Dec 2026): complete** in code and automated tests, except
user buttons and macros, which move to Phase 6 (a macro is an automation
with a manual trigger, FR-07/FR-10):

- S7 read-only spike (`Spikes/S7-Media/RESULT.md`): Bluetooth outputs have
  only per-channel volume.
- `AgentCapabilities`: `ControlsHandler` (apps.launch, processes.quit,
  audio.setVolume/setMute/setOutput, media.key, media.app.command,
  shortcuts.run, state.subscribe filtered by grants), `MacSystemControls`
  (CoreAudio with the channel rule and change listeners, NSWorkspace,
  media keys, fixed Music/Spotify scripts, `/usr/bin/shortcuts` with fixed
  arguments, timeout and output cap), `ControlWidgets`.
- Mac: signed allowlists (`controls.json`), Settings for apps, Shortcuts
  and "allowed while locked" per permission; grant requests (3 per
  device, 10 minutes); persistent audit log with a viewer; grant changes
  restart the device's sessions so the new capabilities apply at once.
- Companion: state and lists from `state.subscribe`; confirmation sheet
  with Face ID or the passcode for `processes.quit` (I9); refusals shown.
- Router: `command.outcome`; tests prove a resent key never runs twice.
- End to end: media controls drive the Mac and show its state; quitting
  needs the confirmation; unlisted apps refused; grant request approved
  live; 3 companions see the same state; outcome survives a reconnect;
  no shell-like operation exists and every command needs a permission.

Build:

- Capability registry and per-device grant management on the Mac.
- Application launch.
- Volume and mute (CoreAudio).
- Media keys (Accessibility) and per-app media control (Apple Events).
- Named Shortcuts.
- User-configurable buttons and manual macros that run on the Mac; native confirmation sheet; execution feedback.
- Permission requests from the companion (`grants.request`).
- Locked-screen policy (`allowedWhileLocked`).
- Idempotency cache and `command.outcome`.
- Audit log.
- Multiple concurrent companions.

Exit criteria:

- Every command is authenticated, authorized, validated and tested.
- No general shell endpoint exists.
- Revoked device cannot invoke commands.
- No command runs twice across reconnect or agent restart tests.
- Missing macOS permissions show as `osPermissionRequired` with guidance.
- Volume availability follows the current output device.

## Phase 4: dashboard builder and iPad experience

**Status (13 Dec 2026): complete** in code and automated tests:

- Protocol: `Dashboard` (pages of widget placements with size and options),
  `dashboards.list` (streams every change to every session),
  `dashboards.save` (revision check, `store.conflict` with the current
  revision), `dashboards.delete`; export format `macbridge.dashboard`
  (layout only, new IDs on import).
- `AgentCatalog.DashboardsHandler`: `dashboards.json` (versioned, signed on
  the Mac, schema-1 fixture), first dashboard from the catalog (Activity
  and Controls pages), limits (20 dashboards, 10 pages, 30 widgets).
- Companion: `DashboardsModel` (live list, edits with revisions, conflict
  notice and reload, import/export), `CompanionCache` per Mac (dashboards
  and catalog) so the dashboard draws offline.
- UI: pages, `SpanGrid` (2 columns on iPhone, 4 on iPad; small, medium,
  large spans), edit mode (move, resize, remove, add from the catalog,
  pages, dashboards), share and import, ⌘E / ⌘[ / ⌘] on iPad; a widget
  the Mac no longer offers shows "needs attention" instead of vanishing.
- Accessibility: edit controls labelled; checked at the largest text size
  (chart axes capped, values scale).
- Tests: model limits and import/export, handler revisions, conflicts,
  persistence and streaming, schema fixture; end to end: two iPhones
  edit one Mac's dashboard live, a stale save conflicts, offline display
  from the cache, export has no addresses or keys.

Build:

- Widget catalog in `AgentCatalog`, with typed configuration schemas.
- Dashboards stored on the Mac (`dashboards.*`), cached on companions, with revision conflicts handled.
- Add/remove/reorder/resize widgets; pages and presets.
- iPad multi-column layouts and keyboard support.
- Import/export of dashboard configuration (no keys).
- Schema migrations.

Exit criteria:

- Dashboard layouts survive upgrades of the Mac app (migration tests from every earlier schema).
- iPhone and iPad paired with the same Mac show the same dashboards.
- Invalid widget configurations show a placeholder instead of failing.
- Accessibility checks pass.

## Phase 5: developer dashboard

**Status (14 Dec 2026): complete** in code and automated tests:

- `StateHub` (AgentRuntime) owns `state.subscribe`; feature packages add
  topic providers; a slow provider is skipped after 3 s.
- `AgentCapabilities/Developer`: `ToolRunner` (absolute path, fixed
  arguments, no shell, reduced environment, timeout, output cap),
  `TestResults` (xcresulttool), `Simulators` (simctl), `GitSummary`
  (hardened flags and environment; a repository whose own config names
  filters, fsmonitor, includes or hooks is refused before git runs),
  `BuildTasks` (libproc), `DeveloperHandler` (feature flag off by default,
  `developer` topic, simulator boot/shutdown with `developer.control`),
  `DeveloperWidgets`.
- Mac: Settings > Developer (switch, results folders, repositories, chosen
  in an open dialog for Files and Folders access).
- ADR-018 risk records for every tool and undocumented interface used.
- Tests: hostile repositories (fsmonitor, clean filter, include) refused
  with nothing run; hooks don't run; parsers on real-format fixtures; the
  real process table; isolation (one failing integration, one hung
  provider); end to end: grants reveal developer state, a simulator
  action reaches the Mac.

Build:

- Xcode results via `xcresulttool`, newest `.xcresult` in chosen folders.
- Simulator list and state via `simctl --json`.
- Git summaries for chosen repositories, with the hardened `git` invocation (6.7).
- Folder selection through an open dialog; Files and Folders permission handling (6.13).
- Long-running task status.
- Integrations behind feature flags.

Exit criteria:

- No undocumented interface without an approved ADR-018 risk record.
- Each integration fails independently without destabilizing the agent.

## Phase 6: automation and notifications

**Status (14 Dec 2026): built**; tests are written and compiled, and run
in the final test pass:

- Protocol: `Automation` (owner, trigger, conditions, up to 20 steps),
  triggers (manual, schedule, interval, Mac events, app launched, metric
  above, webhook), conditions (metric above/below, time window, app
  running), `automations.*`, `notifications.*`; unknown triggers and
  conditions never run.
- `AgentAutomation.AutomationEngine`: validation before saving, owner
  rules (only the owner or the Mac user edits; the owner never changes),
  run-time authorization through the router as `automation(id, owner)`
  (current grant + `automation.unattended.<permission>` when nobody is
  present; a device running a manual automation uses its own grants),
  5-minute limit, no automation can start another, revoking a device
  disables its automations, history (200 runs), alerts (6a) with
  preferences; manual automations are the macros of FR-07 (`MacroState`
  topic and `AutomationWidgets.macros`).
- `WebhookListener` (6.9): 127.0.0.1 only, HMAC-SHA256 over
  timestamp.body, 5-minute window, replay cache, 64 KiB, 30/min per hook;
  secrets in the Keychain, shown once with a curl example.
- Mac: Automations window (list, editor, history, notification
  preferences, webhooks); alerts as macOS notifications.
- Companion: automations list, run, enable (own), history, alerts, local
  notifications while running.

Build:

- Trigger/condition/action model with owners.
- Schedule and Mac event triggers.
- Unattended grants and run-time authorization per step.
- Webhook listener (6.9).
- History, cancellation and limits.
- Notifications 6a: alerts on the Mac, in-app history, local notifications while the companion runs.
- Notifications 6b (optional): iCloud alerts after the spike (ADR-021).
- Notification preferences.

Exit criteria:

- Automation cannot bypass authorization (owner-grant tests pass).
- Revoking a device disables its automations.
- Webhook security tests pass.

## Phase 7: USB connectivity

**Status (14 Dec 2026): built**; tests are written and compiled, and run
in the final test pass. See ADR-016 "As built and security review".
Without a cable, `USBFlowTests` let the agent's bridge dial the iPhone
link over loopback, so the handshake, splice and mutual TLS run for real.

Can start after Phase 1. Build:

- `AgentUSB`: usbmuxd client, device attach/detach, pipe pool.
- iOS USB link: loopback listener, handshake, random single-use splice port.
- `usbLinkKey` issued at pairing.
- Transport selection and make-before-break switching.
- Checks in 7.8.

Exit criteria:

- Checks in 7.8 pass.
- No private API dependency (usbmuxd use recorded under ADR-018).
- Security review of ADR-016 complete.

## Phase 8: release hardening

**Status (14 Dec 2026): built**, pending the final test pass:
string catalogs for both apps (English base); `scripts/release-mac.sh`
(archive, Developer ID export, notarize, staple, appcast entry, draft
release; development zip without a certificate); Sparkle 2.6.4 in the
Mac app, inert until an appcast URL and EdDSA key are set;
`scripts/install-ios.sh` and the build-expiry warning;
`scripts/profile-mac.sh` (Instruments); user guide, privacy notes and
the security review checklist. Profiling runs and the recovery and
upgrade checks belong to the final test pass.

- Accessibility and localization.
- Memory, CPU, energy and network profiling.
- Crash and recovery testing.
- Migration and upgrade tests.
- Mac: signing, notarization, Sparkle updates.
- iOS: signing and installs through the chosen channel; build-expiry warning in the app; renewal routine.
- Permission texts, privacy notes and user documentation.
- Security review and release checklist.

## MVP definition

The first MVP includes:

- macOS menu-bar agent.
- Universal iPhone/iPad companion.
- Bonjour discovery and manual host entry.
- QR pairing with Mac-side approval; per-device identities.
- Mutual TLS session.
- CPU, memory, network and disk dashboard.
- Application launch, volume, media keys.
- Device revocation and audit log.
- Wi-Fi connectivity on trusted networks.
- Agent-driven widgets (renderer level 1).

Not in the MVP: system-wide Now Playing metadata, temperatures and GPU
statistics, automation, webhooks, USB. The full product vision remains;
those modules follow once the connection and capability model is proven.
