# 2. Product Requirements

## 2.1 Scope

The product targets macOS, iOS, and iPadOS. The Mac runs a native Swift
agent distributed with Developer ID and notarization. iPhone and iPad
run one universal SwiftUI companion app, a native renderer for features
defined by the Mac agent ([ADR-020](adr/ADR-020-Agent-Driven-Companion.md)).
Neither app is distributed through the App Store. Wi-Fi is the first supported
transport. USB is implemented over usbmuxd for Developer ID builds
([ADR-016](adr/ADR-016-USB-Transport-via-usbmuxd.md)).

## 2.2 Functional requirements

### FR-01: Agent lifecycle

- The Mac agent can start, stop, and report its lifecycle state.
- The user can choose whether it starts at login, using `SMAppService`.
- The agent opens its network listener only while enabled.
- The agent reports its version, supported protocol versions, and available capabilities.
- The agent sends a `goodbye` message before a planned shutdown, sleep or update so companions do not count it as a failure.

### FR-02: Discovery

- The companion discovers compatible agents using Bonjour (`_macbridge._tcp`).
- Discovery results show a human-readable Mac name and whether the Mac is already paired.
- The user can add a host manually when discovery is unavailable.
- Discovery is never treated as authentication.
- Addresses accepted from discovery, manual entry or a pairing payload are limited to private, link-local and user-VPN ranges (IPv4 10/8, 172.16/12, 192.168/16, 169.254/16, 100.64/10; IPv6 fc00::/7, fe80::/10). Pairing links carry IP addresses only, never host names; IPv4 parts with leading zeros (`192.168.001.1`) are refused because some parsers read them as octal; an IPv6 zone (`%en0`) is accepted only on link-local addresses.
- The agent is discoverable and reachable over the network only on trusted networks (FR-15).

### FR-03: Pairing and device management

- Pairing starts on the Mac, which shows a QR code with the agent's key fingerprint and a one-time code ([ADR-013](adr/ADR-013-Pairing-and-Device-Identity.md)).
- A one-time code has at least 128 random bits, is single use, expires after 5 minutes, and is dropped after 10 wrong attempts.
- `pair.claim` is accepted only while a pairing code is on screen.
- Pairing requires explicit approval on the Mac. The Mac and the companion both show a short comparison code derived from both devices' keys; the user confirms they match.
- Each companion gets its own device identity (key pair). No secret is shared between devices.
- The Mac can list, rename and revoke paired devices. Revocation closes the device's open sessions immediately and prevents new ones.
- A companion can ask for a permission (`grants.request`); the Mac shows a notification with Approve and Deny.
- The companion stores its private key and the agent's pinned key in the Keychain, accessible after first unlock, this device only.
- A companion can be paired with several Macs, and a Mac with several companions.
- If a paired Mac's key no longer matches its pin, the companion shows an "identity changed" screen and offers only pairing again. It never accepts the new key silently.

### FR-04: Secure session

- All network sessions use TLS 1.3 with mutual authentication: the agent's key is pinned, and the companion presents its device certificate.
- The protocol negotiates a supported version, the capability set and the companion's renderer level. The agent supports old companion versions for the window in [4.16](04-Low-Level-Design.md#416-version-compatibility).
- The session supports requests, responses, events, cancellation, heartbeats, and graceful closure.
- Reconnection uses bounded exponential backoff with full jitter.
- Commands carry idempotency keys. After a connection loss, idempotent operations are resent; other commands are resent with the same key only if the agent has not restarted, so no command runs twice ([4.7](04-Low-Level-Design.md#47-command-execution-pipeline-agent)).

### FR-05: System monitoring

- Provide CPU utilization, overall and per core.
- Provide memory usage and memory pressure.
- Provide disk capacity and I/O throughput.
- Provide network throughput by interface, using 64-bit counters.
- Provide battery state and thermal state (`ProcessInfo.thermalState`).
- Temperatures, fan speeds and GPU statistics are optional, off by default, and labelled experimental (undocumented sources, see ADR-018).
- Every value includes timestamp, unit, source, and availability.
- Support Low power, Balanced and High detail sampling profiles.

### FR-06: Process and application management

- List process summaries for the current user's processes.
- Launch installed applications through `NSWorkspace`.
- Quit or force-quit an application only with the separate `processes.signal` grant and a confirmation on the companion with Face ID or the device passcode. Confirmation on the Mac is an optional extra setting.
- Never provide general shell execution.
- Clearly report when an operation is denied or unsupported.

### FR-07: Control deck

- Provide volume and mute control through CoreAudio, reported per output device. Outputs without software volume (HDMI, DisplayPort, AirPlay, some USB DACs) report `unsupported`.
- Provide play/pause, next and previous through system media-key events (requires the Mac user to grant Accessibility; see [ADR-017](adr/ADR-017-Media-Control.md)).
- Provide per-app media control and track information for apps that support Apple Events (Music, Spotify), with the Automation permission.
- Run named macOS Shortcuts chosen by the Mac user, without passing free text from the companion.
- Support user-defined buttons and macros. A macro is an automation with a manual trigger that runs on the Mac (FR-10), so it completes even if the companion goes to the background.
- Show action progress and result state.

### FR-08: Developer dashboard

- Report Xcode build and test results from `.xcresult` bundles through `xcrun xcresulttool`.
- Provide simulator lists and states through `xcrun simctl list --json`.
- Provide Git summaries by running `git` with fixed arguments in folders the Mac user chose in an open dialog, with the repository settings that can run programs turned off ([6.7](06-Security-Architecture.md#67-command-safety)).
- Keep integrations modular and optional; each one fails independently.
- Do not parse undocumented Xcode internals (such as DerivedData activity logs) without a risk record under ADR-018.

### FR-09: Dashboard builder

- Create, rename, duplicate, reorder, and delete dashboards.
- Add, remove, resize, and configure widgets.
- Store dashboards on the Mac they belong to, so every paired iPhone and iPad shows the same ones; each companion keeps an offline copy.
- Widgets come from the agent's widget catalog and are drawn by the companion's renderer ([ADR-020](adr/ADR-020-Agent-Driven-Companion.md)).
- Adapt the presentation to iPhone and iPad.
- Preserve dashboard configuration across app upgrades through versioned migrations.

### FR-10: Automation

- Support local schedules, events, conditions, and action sequences.
- Validate workflows before saving.
- Every automation has an owner (a paired device or the local Mac user) and runs with that owner's current grants (see [section 6.8](06-Security-Architecture.md#68-automation-authorization)).
- Revoking a device disables the automations it owns.
- Running a capability unattended needs its own grant per capability.
- Provide execution history, failure reasons, and pause/disable controls.

### FR-11: Notifications

- Phase 6a: alerts appear on the Mac (`UserNotifications`). The companion keeps an event history and shows local notifications while it is running.
- Phase 6b (optional, off by default): alerts on a backgrounded iPhone through the user's own iCloud ([ADR-021](adr/ADR-021-Optional-iCloud-Alerts.md)). Only a title leaves the Mac.
- Let users choose which events may produce notifications.
- Leave sensitive payloads out of notification content by default.

### FR-12: USB transport

- Connect over a USB cable through usbmuxd, with the Mac agent dialling into the companion app ([ADR-016](adr/ADR-016-USB-Transport-via-usbmuxd.md)).
- Run the same TLS session, with the same identities, over the cable as over Wi-Fi.
- Prefer USB when it is available, fall back to Wi-Fi without changing application behavior.
- Available only in Developer ID builds; hidden in any sandboxed build.

### FR-13: Multiple devices and multiple Macs

- The agent accepts up to 8 concurrent authenticated sessions (configurable). Another session is refused with `session.limit_reached`.
- Monitoring subscriptions from all sessions share one sampler per metric group.
- Conflicting commands (for example two volume changes) are applied in arrival order; the resulting state is published to every session.
- The companion can switch between paired Macs and fails over to another paired Mac when the selected one is unreachable, following the policy in [section 7.7](07-Connectivity-and-USB.md#77-multi-mac-selection-and-failover).

### FR-14: Audit log

- The agent records pairing, revocation, grant changes and every state-changing command with device, capability, outcome and time.
- Entries are redacted (no secrets, no command payload contents beyond identifiers).
- The log is local, rotated at 5 MB, kept for 30 days, and viewable in the Mac app.

### FR-15: Trusted networks

- The agent listens and advertises only on networks the user trusted ([ADR-019](adr/ADR-019-Trusted-Networks.md)).
- Pairing trusts the current network. Other networks are trusted from the menu bar ("Share on this network").
- Trusted networks are listed, labelled and removable in the Mac settings.
- USB works on any network.

### FR-16: Agent-driven companion

- Widgets, dashboards and actions are defined by the agent and drawn by the companion's native renderer ([ADR-020](adr/ADR-020-Agent-Driven-Companion.md)).
- A new feature that fits the renderer's primitives needs only a Mac app update.
- An older companion shows a fallback or "Update the iPhone app" for widgets it can't draw, never an error screen.
- The companion works offline with the last cached catalog and dashboards, marked as stale.

### FR-17: Mac session environment

- Only the macOS user currently at the screen serves devices; other users' agents pause ([4.17](04-Low-Level-Design.md#417-mac-session-environment)).
- Each permission has an "allowed while locked" setting; defaults in 4.17.
- The agent sends a goodbye before sleep, and prevents App Nap while a device is connected.
- Optional "Keep Mac awake while connected", off by default, on power adapter only.

### FR-18: Diagnostics

- Both apps can create a redacted diagnostics file on request: versions, capability states, connection and error history, recent logs.
- Nothing is sent automatically; the user decides whether to share the file.

## 2.3 Non-functional requirements

| ID     | Requirement | Measure |
|--------|-------------|---------|
| NFR-01 | Security: authenticated, encrypted sessions and least privilege | Security test suite in [9.6](09-Testing-and-Quality.md#96-security-tests) passes |
| NFR-02 | Performance: bounded sampling and backpressure | Targets in [1.8](01-Product-Concept.md#18-success-measures); no unbounded queue |
| NFR-03 | Reliability: reconnect and recover without corrupting state | Reliability tests in 9.4 pass |
| NFR-04 | Compatibility: protocol version negotiation | Support window in [4.16](04-Low-Level-Design.md#416-version-compatibility); compatibility tests for every supported companion version |
| NFR-05 | Maintainability: independent packages, enforced dependency direction | Package matrix in 3.4 checked in CI |
| NFR-06 | Testability: deterministic unit tests and simulated agent | Core packages tested with `swift test`, no device needed |
| NFR-07 | Accessibility: Dynamic Type, VoiceOver, contrast and keyboard support | Checks in 9.5 pass |
| NFR-08 | Privacy: local-first, minimal collection, clear disclosures | No network traffic except to paired devices and user-enabled integrations |
| NFR-09 | Observability: structured logs, secrets and sensitive values redacted | `os.Logger` with privacy annotations; secret scan in CI |
| NFR-10 | Resilience: unsupported metrics and permission failures represented explicitly | Every capability reports an availability state |
| NFR-11 | Localization: all user-visible text localizable, including text in agent-sent definitions | String catalogs in both apps; the agent localizes definitions for the locale sent in `session.hello` |

## 2.4 Permissions and authorization

Capabilities are grouped into permission categories:

| Permission | Sensitivity | Notes |
|---|---|---|
| `system.metrics.read` | Low | Granted by default at pairing |
| `processes.read` | Low | |
| `developer.status.read` | Low | |
| `developer.control` | Medium | Boot and shut down simulators |
| `applications.launch` | Medium | |
| `media.control` | Medium | Volume, media keys, per-app media |
| `shortcuts.execute` | High | Only Shortcuts the Mac user listed; a Shortcut can run scripts |
| `automation.manage` | High | Create and edit automations |
| `automation.unattended.<capability>` | High | Let an automation use a capability without a person present |
| `processes.signal` | High | Quit or force-quit; confirmation required |

A paired device receives only `system.metrics.read` by default. The Mac
user grants further permissions per device and may revoke them at any
time. A companion can ask for a permission with `grants.request`; the
Mac shows a notification with Approve and Deny.

Each permission also has an **allowed while locked** setting. By
default, reading metrics, processes and developer status, and media
control, work while the Mac's screen is locked; launching apps, running
Shortcuts, quitting processes and starting automations from a companion
do not ([4.17](04-Low-Level-Design.md#417-mac-session-environment)).

## 2.5 Out of scope for initial release

- Public-internet remote access (a user-managed VPN such as Tailscale works through manual host entry, but is not a supported feature).
- Cloud account, cloud synchronization, or mandatory analytics.
- Arbitrary remote terminal.
- Privileged kernel or system extensions.
- Guaranteed monitoring while the iOS app is suspended.
- Cross-platform Windows/Linux agent.
- Any App Store edition, Mac or iOS.
- Waking a sleeping Mac remotely, or access after a restart before a user logs in.
- Alerts on a backgrounded iPhone without the optional iCloud feature (ADR-021).
- Downloading code, scripts or web content into the companion (ADR-020).
- System-wide "Now Playing" metadata through private frameworks.
- Pairing over USB without a QR scan.

## 2.6 Acceptance criteria for first vertical slice

1. Mac agent advertises a Bonjour service.
2. iOS companion discovers it on the same local network.
3. The user scans the QR code, compares the codes and approves on the Mac.
4. Companion establishes a mutually authenticated TLS session pinned to the agent's key.
5. Agent streams a typed metrics event.
6. Companion renders values and freshness state.
7. Disconnect/reconnect is handled without app restart and without duplicate commands.
8. Unpaired clients cannot read metrics or invoke commands.
9. A revoked device's open session is closed, and it cannot establish a new one.
10. Automated tests cover framing, envelope decoding, pairing, authorization, the connection state machine and reconnection.
11. On a network that is not trusted, the agent does not answer on the bridge port.
12. The metrics widget is drawn from a definition sent by the agent.

## 2.7 Traceability

| Requirement | Phase | Main tests |
|---|---|---|
| FR-01 Agent lifecycle | 1 | Agent lifecycle integration test |
| FR-02 Discovery | 1 | Discovery integration test; address filter unit tests |
| FR-03 Pairing | 1 | Pairing unit and negative tests; revocation E2E |
| FR-04 Secure session | 1 | Framing, envelope, TLS identity, state machine tests |
| FR-05 Monitoring | 2 | Provider adapter tests with fakes; counter wrap tests |
| FR-06 Processes | 3 | Authorization negative tests; launch E2E |
| FR-07 Control deck | 3 | Capability tests; TCC-denied path tests |
| FR-08 Developer | 5 | xcresult and simctl parser tests with fixtures |
| FR-09 Dashboards | 4 | Schema migration tests; save-conflict tests between two companions |
| FR-10 Automation | 6 | Owner-grant evaluation tests; revocation disables automations |
| FR-11 Notifications | 6 | Payload redaction tests; iCloud alert spike (6b) |
| FR-12 USB | 7 | usbmuxd message and handshake tests; failover tests |
| FR-13 Multi-device | 3 | Concurrent session and coalescing tests |
| FR-14 Audit | 3 | Redaction and rotation tests |
| FR-15 Trusted networks | 1 | Fingerprint unit tests; untrusted-network port test |
| FR-16 Agent-driven companion | 1 | Definition decoding, limits and fallback tests; compatibility matrix |
| FR-17 Mac session environment | 1 | User-switch, sleep, App Nap and locked-policy tests |
| FR-18 Diagnostics | 1 | Redaction tests on the diagnostics file |
