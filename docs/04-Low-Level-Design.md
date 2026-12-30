# 4. Low-Level Design (LLD)

The Swift below is illustrative. The wire representation is fixed by
[ADR-014](adr/ADR-014-Wire-Protocol.md) and covered by schema tests.

## 4.1 Identifiers and core domain types

Identifiers are typed wrappers, not bare strings, so a permission can't
be passed where an operation is expected.

```swift
public struct OperationID: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String            // "metrics.subscribe", "apps.launch"
}

public struct PermissionID: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String            // "system.metrics.read", "media.control"
}

public struct CapabilityDescriptor: Codable, Sendable, Identifiable {
    public let id: OperationID             // what the companion can call
    public let version: Int
    public let permission: PermissionID    // what the Mac user grants
    public let availability: Availability
    public let apiTier: APITier            // ADR-018
    public let requiresConfirmation: Bool  // native confirmation sheet on the companion (6.7)
    public let allowedWhileLocked: Bool    // current setting for the Mac's locked screen (4.17)
}

public enum Availability: String, Codable, Sendable {
    case available
    case permissionRequired   // the Mac user has not granted it to this device
    case osPermissionRequired // macOS privacy permission (Accessibility, Automation) is missing
    case disabled             // turned off in Mac settings (for example experimental sensors)
    case unsupported          // this Mac or macOS version can't provide it
}

public enum APITier: String, Codable, Sendable {
    case publicAPI, documentedTool, undocumented
}

public struct AgentIdentity: Codable, Sendable {
    public let agentID: UUID               // stable per Mac installation
    public let instanceID: UUID            // new on every agent start (see 4.7)
    public let displayName: String
    public let agentVersion: String
    public let protocolVersions: ClosedRange<Int>
}
```

Relationship: one **permission** covers one or more **operations**. The
agent's capability list tells the companion, per operation, whether it
can be called right now and why not.

## 4.2 Message envelope

Every frame holds one JSON object. The header is flat; the body is a
nested JSON object typed by `op`, never a base64 `Data` blob.

```swift
public struct Envelope<Body: Codable & Sendable>: Codable, Sendable {
    public let v: Int                  // protocol version
    public let id: UUID                // unique per message
    public let kind: MessageKind
    public let op: OperationID?        // required for request; echoed on response
    public let re: UUID?               // response/cancel: the request it answers
    public let stream: UUID?           // event: the subscription it belongs to
    public let seq: UInt64?            // event: per-stream sequence, starts at 1
    public let idem: UUID?             // request: idempotency key for commands
    public let deadlineMs: Int?        // request: client gives up after this
    public let sentAt: Date            // sender's clock; informational only (4.11)
    public let body: Body?
    public let error: WireError?       // response only; exactly one of body / error
}

public enum MessageKind: String, Codable, Sendable {
    case request, response, event, cancel, heartbeat, goodbye
}

public struct WireError: Codable, Sendable, Error {
    public let code: String            // stable, e.g. "auth.permission_not_granted"
    public let message: String         // safe to show; no internal detail
    public let retryable: Bool
}
```

Decoding is two-step:

1. Decode `EnvelopeHeader` (all fields except `body`) from the frame.
2. Look up `op` (and `kind`) in the `OperationRegistry`, which returns the body type, and decode `Envelope<ThatBody>` from the same bytes.

An unknown `op` gets a response with `protocol.unknown_operation`; an
unknown `kind` closes the session with a `goodbye` carrying
`protocol.violation`.

Wire rules:

- Frames are length-prefixed (4-byte big-endian length) by `BridgeFramer`, an `NWProtocolFramer`; maximum frame 1 MiB, maximum before authentication 4 KiB. Each connection's framer starts at 4 KiB and is raised to 1 MiB by a local control message once `session.hello` succeeds (nothing is sent on the wire), so an unauthenticated peer can't make the agent buffer a large frame. The companion raises its own limit as soon as TLS is up: by then the Mac's key has been checked against the pin, and the `Welcome` (which lists every capability) can be larger than 4 KiB. An oversized length fails the connection as soon as the 4-byte header arrives; a zero-length frame is a protocol violation.
- JSON with ISO 8601 UTC dates with milliseconds (`2026-12-13T10:00:00.000Z`; whole seconds are accepted), UUIDs as upper-case strings (either case is accepted), keys in camelCase and sorted, `snake_case` not used. A response echoes the request's `op`.
- Strict decoding: required fields must exist; unknown fields are ignored (forward compatibility).
- No class or type names in payloads.
- Schema fixtures for every supported version are kept in `BridgeProtocol/Tests/Fixtures`.

## 4.3 Operations

| Operation | Kind | Permission | Idempotent | Body → Result |
|---|---|---|:-:|---|
| `pair.claim` | request | none (pre-auth only) | no | `PairClaim` → `PairPending {comparisonCode, approvalTimeoutSeconds}` |
| `pair.result` | request | none (pre-auth only) | yes | `Empty` → `PairResult`, sent when the Mac user approves; `pair.rejected` / `pair.code_expired` errors otherwise. Long-running: `deadlineMs` covers the approval timeout |
| `session.hello` | request | none (pre-auth only) | yes | `Hello` → `Welcome` |
| `capabilities.list` | request | any session | yes | → `[CapabilityDescriptor]` |
| `metrics.snapshot` | request | `system.metrics.read` | yes | `MetricsQuery` → `MetricsSnapshot` |
| `metrics.subscribe` | request + events | `system.metrics.read` | yes | `MetricsSubscription` → stream of `MetricsSnapshot` |
| `processes.list` | request | `processes.read` | yes | → `[ProcessSummary]` |
| `apps.launch` | request | `applications.launch` | no | `LaunchApp` → `LaunchResult` |
| `audio.setVolume` | request | `media.control` | yes (absolute value) | `SetVolume` → `AudioState` |
| `media.key` | request | `media.control` | no | `MediaKey` → `Ack` |
| `shortcuts.run` | request | `shortcuts.execute` | no | `RunShortcut` → `ShortcutResult` |
| `processes.quit` | request | `processes.signal` | no | `QuitApp {bundleID, force}` → `Ack` (confirmation on the companion; 6.7) |
| `command.outcome` | request | any session | yes | `idem` key → cached result or `unknown` |
| `state.subscribe` | request + events | any session | yes | → stream of device/grant/agent state changes |
| `device.forget` | request | any session | yes | → `Ack`; the agent deletes this device's record |
| `grants.request` | request | any session | yes | `GrantRequest` → `Ack`; the Mac shows Approve / Deny |
| `ui.catalog` | request | any session | yes | `{rendererLevel}` → `WidgetCatalog` (4.14) |
| `dashboards.list` | request | any session | yes | → `[Dashboard]` |
| `dashboards.save` | request | any session | yes (by revision) | `Dashboard` → `{revision}`; stale revision → `store.conflict` |
| `dashboards.delete` | request | any session | yes | `{id, revision}` → `Ack` |
| `diagnostics.collect` | request | any session | yes | → redacted agent diagnostics file |

As built in Phase 3: `state.subscribe` takes `{topics}` ("audio",
"media", "apps", "shortcuts"; each needs its permission) and streams
`StateSnapshot {values: {path: StateItem}}`; actions take typed bodies
(`LaunchApp`, `QuitApp` with `confirmed`, `SetVolume` 0–100, `SetMute`,
`SetOutput`, `MediaKeyPress`, `MediaAppCommand`, `RunShortcut`), all
answering `Empty`; `grants.request` takes `{permission}`;
`command.outcome` answers `{status: succeeded|failed|unknown, error?}`.

`state.subscribe` is answered by `StateHub` (`AgentRuntime`), which
merges topic providers registered by feature packages (controls:
audio, media, apps, shortcuts; developer). Each provider read has a
3-second limit, so a hung integration never stalls the others. Phase 5's
developer status is the `developer` topic (`developer.results`,
`developer.simulators`, `developer.repos`, `developer.tasks`, needing
`developer.status.read`) instead of separate list operations; simulator
actions are `developer.simulators.boot` / `.shutdown` (`developer.control`).

Operations added by later phases. Each phase starts by adding its rows
to the table above, with body types and fixtures:

| Phase | Operations |
|---|---|
| 3 | `apps.list`, `shortcuts.list`, `audio.outputs`, `audio.setMute`, `media.app.state`, `media.app.command` (Music, Spotify; `open` opens the app without playing), `apps.icon` (an app's 96 px PNG by bundle ID, for Open Apps and Running Apps; level 6), `media.artwork`, `macros.run` |
| 5 | `developer.results.latest`, `developer.simulators.list`, `developer.git.summary`; 2026-12-29: `servers.stop`, `servers.restart` (`ServerRef {id: "pid:start"}`, `processes.signal`, confirmed on the device), `bluetooth.connect`, `bluetooth.disconnect` (not input devices), `bluetooth.disconnectInput` (keyboards, mice, trackpads; confirmed) (`BluetoothDeviceRef {address}`, `media.control`); state topics `servers` (`developer.status.read`) and `bluetooth` (`metrics.read`); `system.lock`, `system.wake`, `system.keepAwake` (`KeepAwakeRequest {on, duration}`, permission `system.power`; state topic `system`) |
| 6 | `automations.list`, `automations.save`, `automations.setEnabled`, `automations.run`, `automations.history`, `notifications.history`, `notifications.preferences` |

```swift
public struct MetricsSubscription: Codable, Sendable {
    public let groups: Set<MetricGroup>      // cpu, memory, disk, network, power, thermal
    public let profile: SamplingProfile
}

public struct MetricsSnapshot: Codable, Sendable {
    public let capturedAt: Date              // agent clock
    public let values: [MetricValue]
    public let sampledAt: [String: Date]?    // per group: when its values were read (nil from older agents)
}

public struct MetricValue: Codable, Sendable {
    public let id: MetricID                  // "cpu.total", "net.en0.rx"
    public let value: MetricReading?         // nil unless availability == .available
    public let availability: Availability
    public let source: String                // "host_processor_info", "smc"
}

public enum MetricReading: Codable, Sendable {
    case percent(Double)                     // 0...100
    case bytes(UInt64)
    case bytesPerSecond(Double)
    case celsius(Double)
    case level(String)                       // memory pressure "normal"/"warn"/"critical", thermal state
    case count(Int)
}
```

The unit is part of the reading's type, so there is no free-text unit
field to mismatch.

## 4.4 Domain protocols

```swift
public protocol MetricsProviding: Sendable {
    func snapshot(_ groups: Set<MetricGroup>) async throws -> MetricsSnapshot
    func updates(_ groups: Set<MetricGroup>, profile: SamplingProfile)
        -> AsyncThrowingStream<MetricsSnapshot, Error>
}

public protocol ApplicationLaunching: Sendable {
    func launch(bundleIdentifier: String) async throws -> LaunchResult
}

public protocol Authorizing: Sendable {
    func authorize(_ principal: Principal, _ op: OperationID) async -> AuthorizationDecision
}

public enum Principal: Sendable, Hashable {
    case device(UUID)                        // a paired companion
    case automation(id: UUID, owner: Owner)  // see 6.8
    case localUser                           // the person at the Mac
}

public protocol BridgeClock: Sendable {      // injected; tests use ManualClock (BridgeTestSupport)
    var now: TimeInterval { get }            // monotonic seconds (system uptime), not wall-clock time
    func sleep(for seconds: TimeInterval) async throws
}
```

Agent-only protocols, in `AgentRuntime`:

```swift
public protocol OperationHandler: AvailabilityReporting {
    var policies: [OperationPolicy] { get }   // op, read/command, permission, locked policy, confirmation, rate limit
    func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody
}

public protocol AuditSink: Sendable {
    func record(_ entry: AuditEntry) async
}

public protocol SessionEnvironment: Sendable {     // 4.17
    var isActiveConsoleUser: Bool { get async }
    var isScreenLocked: Bool { get async }          // true when unknown
    var events: AsyncStream<EnvironmentEvent> { get }  // sleep, wake, user switch, lock
}
```

Provider protocols live in `BridgeCore`; agent runtime protocols live in
`AgentRuntime`. Implementations live in the feature packages, and the
Mac app registers each `OperationHandler` with the router at startup
(3.4), so the server never imports a feature package.

## 4.5 Application use cases

Companion: `DiscoverAgents`, `PairWithAgent`, `ConnectToAgent`,
`ObserveConnection`, `SubscribeToMetrics`, `LaunchApplication`,
`ExecuteControlAction`, `SyncCatalog`, `SaveDashboard`, `SwitchAgent`, `ForgetAgent`.

Agent: `ApprovePairing`, `ManageTrustedDevices`, `GrantPermission`,
`RevokeDevice`, `CreateAutomation`, `RunAutomation`, `ReviewAuditLog`.

Use cases own orchestration and validation, not UI state.

## 4.6 Connection state machine (companion)

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Connecting: paired Mac selected
    Idle --> Discovering: no paired Mac
    Discovering --> Connecting: paired Mac found
    Discovering --> Claiming: QR scanned
    Claiming --> AwaitingApproval: code accepted, comparison code shown
    Claiming --> Discovering: bad code, expired code or key mismatch
    AwaitingApproval --> Connecting: approved on Mac
    AwaitingApproval --> Discovering: rejected, timed out or cancelled
    Connecting --> Authenticating: transport up (Wi-Fi or USB)
    Connecting --> Reconnecting: timeout or unreachable
    Authenticating --> Negotiating: mutual TLS established
    Authenticating --> IdentityChanged: agent key does not match pin
    Connecting --> IdentityChanged: agent key does not match pin (TCP and TLS complete as one step)
    Negotiating --> Connected: hello accepted
    Negotiating --> Unpaired: device unknown or revoked
    Negotiating --> Failed: no common protocol version
    Connected --> Reconnecting: connection lost or heartbeat timeout
    Connected --> Reconnecting: goodbye (agent restarting)
    Connected --> MacUnavailable: goodbye (sleeping, user switched, sharing paused)
    MacUnavailable --> Connecting: Mac reappears in Bonjour, USB link up, or slow probe answers
    IdentityChanged --> Claiming: user scans a new QR code
    IdentityChanged --> Discovering: user removes this Mac
    Connected --> Suspended: app moved to background
    Connected --> Unpaired: revoked while connected
    Connected --> Idle: user disconnects
    Suspended --> Connecting: app back in foreground
    Reconnecting --> Connecting: backoff elapsed or network path changed
    Reconnecting --> Failed: unreachable for 2 minutes
    Failed --> Connecting: user retries or slow probe answers
    Failed --> Discovering: user chooses another Mac
    Unpaired --> Discovering: local credentials deleted
```

Rules:

- One state machine per selected Mac, in `BridgeCore`, exposed to SwiftUI as one `@Observable` model. Views never keep their own connection flags.
- Every reconnect goes through `Authenticating` and `Negotiating` again, then re-subscribes (5.5).
- `Suspended`: on `scenePhase == .background` the client keeps the session for a 25 s grace period (a background task), so locking the phone for a moment doesn't drop the Mac. Back in time, nothing reconnects. When the grace ends, or iOS ends the background time sooner, the client sends `goodbye(backgrounding)` and closes. iOS would suspend the socket anyway; closing cleanly lets the agent free the session at once.
- A `goodbye` from the agent does not count towards the 2-minute failure window.
- Backoff: 0.5 s base, doubling, capped at 30 s, full jitter. A network path change (`NWPathMonitor`) or a USB link coming up skips the wait.
- In `Failed`, a slow probe runs every 60 s while the app is in the foreground.
- Implemented in `BridgeCore.ConnectionMachine` as a pure function of (state, event, time, random source) that returns the new state and a list of effects (`openConnection`, `scheduleRetry(after:)`, `raiseFrameLimit`, `closeConnection(goodbye:)`, …); the app performs the effects. Events that don't apply to the current state are ignored. One test per transition.
- Backgrounding from any connecting or waiting state (not only `Connected`) goes to `Suspended`, cancelling retries and probes.
- A goodbye with `restarting`, or a reason the companion doesn't know, is retried at once with the first backoff step; it doesn't start the failure window. `sleeping`, `userSwitched` and `paused` go to `MacUnavailable`; `revoked` goes to `Unpaired`.
- `Failed` because of no common protocol version has no slow probe: an app has to be updated first.
- `Unpaired` deletes the Keychain items and the cached catalog and dashboards for that Mac. The dashboards themselves live on the Mac.
- `IdentityChanged` is a full-screen warning: it explains the usual causes (new Mac, reinstall) and offers only a new pairing. The new key is never accepted automatically.
- `MacUnavailable` shows the reason from the goodbye ("Mac asleep", "Used by another account", "Sharing paused"). It does not count towards the 2-minute failure window; a slow probe runs every 60 s.

## 4.7 Command execution pipeline (agent)

1. Read frame; enforce size limit for the session state (4 KiB pre-auth, 1 MiB after).
2. Decode header; check `v` and `kind`.
3. Pre-auth sessions may only send `pair.claim`, `pair.result` or `session.hello`; anything else closes the session.
4. Resolve the device from the TLS client certificate's SPKI; check it is not revoked.
5. Authorize `(principal, op)`, including the locked-screen policy (`allowedWhileLocked`, 4.17).
6. Decode and validate the typed body (sizes, bundle ID format, ranges).
7. Idempotency: if `idem` was seen for this device in this agent instance, return the stored result without running again.
8. Apply the rate limit, the deadline and the confirmation policy. An operation with `requiresConfirmation` must carry `confirmed: true`, which only the companion's native confirmation sheet sets. Mac-side confirmation is an optional setting.
9. Execute through a narrow adapter.
10. Store the result under `idem` (in memory, 10 minutes, 1,000 entries per device).
11. The router's audit layer records a redacted entry for every state-changing operation.
12. Return a typed response.

As built: `OperationRouter` in `AgentServer` runs steps 5–12 for every
operation a feature handler registers; `session.hello`, pairing,
`capabilities.list` and `device.forget` are handled by the session itself.
The device record is read again for every request, so a revocation or a
grant change applies to the next request without reconnecting. The
deadline races the handler without waiting for it: a handler that ignores
cancellation can't hold the answer back (found by the router tests).

**Retry after reconnect.** The `Welcome` message carries the agent's
`instanceID`. For requests that never got a response:

- Idempotent operations are resent.
- Non-idempotent commands are resent with the **same** `idem` key only if `instanceID` is unchanged; the agent then returns the stored result instead of running twice.
- If `instanceID` changed (agent restarted, cache lost), the command is not resent. The UI shows "outcome unknown" and refreshes the affected state.

**Rate limits** per device: 60 read requests and 20 commands per 10 s;
5 `apps.launch` per minute; 1 `processes.quit` per 5 s. Exceeding a
limit returns `auth.rate_limited` with `retryable: true`.

## 4.8 Monitoring pipeline

```text
Sampling scheduler (one per metric group)
    -> Metric adapter (Mach / sysctl / IOKit)
        -> Normalize (deltas, 64-bit counters, units)
            -> Snapshot
                -> Fan-out to subscribed sessions
                    -> Per-session event lane (latest value wins)
                        -> Session writer
```

- Each value has id, reading, capture time, availability and source.
- CPU and network are deltas between two samples; the first sample after start reports `unsupported` → `available` on the second.
- Network counters use the interface MIB (`sysctl` `CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, <index>, IFDATA_GENERAL`), which returns full 64-bit `if_data64` byte counts. Spike S6 found that `NET_RT_IFLIST2` returns them truncated to 32 bits for an ordinary app on macOS 26, and `getifaddrs` gives 32-bit counters too; both wrap after 4 GiB.
- CPU busy % = (user + nice + system) ÷ all ticks between two samples, per core and in total; tick counters are 32-bit, so differences use wrapping subtraction.
- Memory follows Activity Monitor: Memory Used = App Memory (anonymous − purgeable pages) + Wired + Compressed (pages held by the compressor), from `host_statistics64`; pressure is `kern.memorystatus_vm_pressure_level` as macOS reports it.
- Disk capacity "available for important usage" costs about 20 ms per read, so it is only sampled on the slow schedule (4.9).
- Public APIs only by default; experimental sensors are separate adapters (ADR-018).

As built (`AgentMonitoring`): `MetricsHub` handles `metrics.subscribe`
and `metrics.snapshot`; `SystemMetricReader` uses the S6 readers;
`SimulatedMetricReader` serves tests. Each subscriber's events carry the
newest value of every metric in its groups, on a newest-only stream, so a
skipped event loses nothing. Monitoring widgets (`MonitoringWidgets`) are
part of the agent's catalog. Any frame nested deeper than 32 levels is
refused before decoding.

**Backpressure.** Each session has two outbound lanes:

- Control lane (responses, errors, heartbeats, goodbye): never dropped; if it holds more than 256 messages, the session is closed as too slow.
- Event lane: per stream, only the newest unsent snapshot is kept, so a slow client sees fresh data rather than a backlog. `seq` still increases, so the client can see that it skipped samples.

## 4.9 Sampling profiles

| Group | Low power | Balanced | High detail |
|---|---|---|---|
| CPU, memory | 5 s | 2 s | 1 s |
| Network | 5 s | 2 s | 1 s |
| Disk capacity | 60 s | 30 s | 10 s |
| Disk I/O | 10 s | 5 s | 2 s |
| Power, thermal | on change + 60 s | on change + 30 s | on change + 10 s |

- Sampling is per metric group, never one global timer.
- A group samples at the fastest rate any current subscriber asked for, and stops when no session subscribes to it.
- Multiple widgets in one companion share one subscription per group; multiple companions share one sampler.

## 4.10 Dashboard model

```swift
struct Dashboard: Codable, Identifiable {
    let id: UUID
    var schemaVersion: Int
    var revision: Int              // increases on every save; used for conflict checks
    var agentID: UUID?             // the Mac it belongs to; nil = unlinked
    var name: String
    var pages: [DashboardPage]
}

struct DashboardWidget: Codable, Identifiable {
    let id: UUID
    var kind: WidgetKind           // defined in the agent's widget catalog (4.14)
    var configVersion: Int
    var configuration: WidgetConfiguration   // typed per kind, validated on load
    var layout: WidgetLayout
}
```

- In the agent's catalog, each widget kind registers a configuration type, a current `configVersion` and migrations from older versions.
- A configuration that fails validation is shown as a "needs attention" placeholder, never dropped silently.
- Configurations never contain code, scripts or secrets.
- Dashboards are owned and stored by the agent (`AgentCatalog`, in `AgentStore`) and edited through `dashboards.*`. Every paired iPhone and iPad sees the same dashboards for a Mac.
- The companion keeps a read cache for offline display. A save carries the revision it was based on; a stale revision gets `store.conflict`, and the companion reloads and shows the newer version.
- Widget kinds, their configuration types and their migrations live in the agent's catalog, not in the companion.

## 4.11 Clocks and freshness

- Device clocks differ, so freshness is never computed by comparing `capturedAt` with the companion's clock.
- Each heartbeat (every 10 s) carries the agent's current time. The companion keeps the offset between agent time and its own monotonic clock, and computes "last updated N seconds ago" from that.
- A value is shown as stale after 3 missed sampling intervals, and the dashboard shows the connection state alongside.

## 4.12 Error model

Domain errors map to stable wire codes and then to presentation:

| Area | Codes (examples) |
|---|---|
| Discovery | `discovery.none_found`, `discovery.local_network_denied` |
| Pairing | `pair.code_invalid`, `pair.code_expired`, `pair.rejected`, `pair.key_mismatch` |
| Connection | `conn.timeout`, `conn.unreachable`, `conn.identity_changed`, `conn.version_unsupported`, `conn.mac_unavailable`, `session.limit_reached` |
| Authorization | `auth.permission_not_granted`, `auth.device_revoked`, `auth.device_unknown`, `auth.rate_limited`, `auth.mac_locked`, `auth.confirmation_required` |
| Command | `cmd.invalid_input`, `cmd.unsupported`, `cmd.os_permission_required`, `cmd.failed`, `cmd.outcome_unknown` |
| Monitoring | `metrics.unavailable`, `metrics.provider_failed` |
| Persistence | `store.migration_failed`, `store.unavailable`, `store.conflict` |
| UI definitions | `ui.renderer_unsupported`, `ui.definition_invalid` |

Logging, inline status, toast, alert and full-screen recovery are
presentation policies, not separate error types.

## 4.13 Concurrency rules

- Swift 6 language mode with strict concurrency checking.
- Actors protect mutable shared state (session manager, device registry, idempotency cache, sampler).
- `AsyncSequence`/`AsyncStream` for events; every stream has an explicit buffering policy.
- Every long-running task has defined cancellation; cancelling a subscription cancels its sampler demand.
- Network.framework callbacks run on a dedicated serial queue and hand off to actors.
- Nothing blocks the main actor; UI-facing state is updated on the main actor only.

## 4.14 UI definitions

Specified in [ADR-020](adr/ADR-020-Agent-Driven-Companion.md).

```swift
public struct WidgetCatalog: Codable, Sendable {
    public let catalogVersion: Int
    public let widgets: [WidgetDefinition]
}

public struct WidgetDefinition: Codable, Sendable, Identifiable {
    public let id: WidgetKind                  // "cpu.gauge", "media.controls"
    public let minRendererLevel: Int
    public let title: String                   // localized by the agent for the companion's locale
    public let root: UINode
    public let fallback: UINode?               // for renderers below minRendererLevel
    public let options: [WidgetOption]         // user-configurable settings, typed
}

public indirect enum UINode: Codable, Sendable {
    case stack(axis: Axis, children: [UINode])
    case grid(columns: Int, children: [UINode])
    case text(String, style: TextStyle)
    case value(DataBinding, format: ValueFormat)
    case gauge(DataBinding, range: ClosedRange<Double>, thresholds: [Threshold])
    case chart(DataBinding, kind: ChartKind, windowSeconds: Int)
    case button(label: String, symbol: String?, action: ActionRef)
    case toggle(label: String, state: DataBinding, action: ActionRef)
    case slider(state: DataBinding, range: ClosedRange<Double>, action: ActionRef)
    case unknown(type: String)                 // rendered as a placeholder
    // … the other level-1 primitives in ADR-020
}

public enum DataBinding: Codable, Sendable {
    case metric(MetricID)                      // from metrics.subscribe
    case state(String)                         // from state.subscribe, e.g. "audio.volume"
}

public struct ActionRef: Codable, Sendable {
    public let op: OperationID
    public let params: [String: ParamValue]    // literals, or "$value" from the control
}
```

**Frozen for renderer level 1 (2026-12-13, decision log):** 14 primitives:
`stack`, `grid`, `text`, `value`, `gauge`, `chart`, `button`, `slider`,
`toggle`, `list`, `picker`, `progress`, `badge`, `symbol`. Each node is a
JSON object tagged by `type` with its fields beside it (built:
`BridgeProtocol/UI`, drawn by `CompanionRenderer`).

- `list`: `{"type":"list","bind":{"collection":"process.top"},"row":<node>,"limit":20}`. Inside `row`, `{"item":"field"}` bindings read the row and an action parameter `"$item.<field>"` becomes that field. Lists don't nest; at most 100 rows.
- `picker`: `bind` is the current value (`{"state":…}`), `options` a state binding to rows with `id` and `label`; the action receives `"$value"`.
- `progress` (linear), `badge` (fixed text or a bound value, coloured by named level or thresholds; level words such as "warning" colour it), `symbol` (SF Symbols only, with an accessibility label).
- Level 2 and 3 additions are listed in ADR-020. Level 3 adds the `artwork` primitive (a picture fetched by id with `media.artwork`: `{id}` → `{id, jpeg}`, at most 64 KB, permission `media.control`), `stack.whenState`, glass and disabled buttons, styled and scrolling text values, the round icon toggle and the slider's trailing symbol.
- `ui.catalog` answers `{catalogVersion, definition}` where `definition` is the catalog as **JSON text**, or nil when the companion's `cachedVersion` is current. The companion checks size and raw nesting before decoding and decodes each widget on its own, so one bad widget never fails the message or the rest of the catalog (S5 findings 1–2). Agents derive the version from the content.
- Widget actions are sent as `ActionParams` (the resolved parameters as a flat object), which the agent decodes with the operation's own type. The companion therefore needs no code per operation; a response or event for an operation it doesn't know is accepted without its body (forward compatibility, ADR-020).
- Controls show the Mac's confirmed state; while an action is in flight the next change for the same operation waits, and only the newest is sent (S5 finding 6).

Rules:

- An unknown node type decodes to `.unknown` and renders as a placeholder; the rest of the screen still works.
- Limits: tree depth 8, 500 nodes per screen, strings 200 characters, catalog 256 KiB. A definition over a limit is rejected with `ui.definition_invalid`.
- An `ActionRef` must name an operation in the capability list. The companion disables the control when that capability is not `available` and shows why.
- The companion formats numbers, units and dates for its own locale; the agent sends raw values.
- The companion caches the catalog by `agentID` and `catalogVersion`, and reloads it when `state.subscribe` reports `catalogChanged`.

## 4.15 Agent persistence and migrations

- Files in `~/Library/Application Support/MacBridge`: `devices.json` (devices and grants), `automations.json`, `dashboards.json`, `networks.json`, and the audit files.
- Each file has two lines: a header `{"schemaVersion":n,"revision":r,"signature":"…"}` and the data as compact JSON. Keeping the data on its own line lets the signature cover its exact bytes, with no re-encoding, while the file stays readable.
- `devices.json` is signed: the HMAC-SHA256 covers `"<file name>|<schemaVersion>|<revision>|" + data`, so a file can't be swapped with another store's file or given an edited header (6.10). The key is a 256-bit generic password in the data-protection Keychain, this device only (`KeychainStoreKey`).
- Implemented by `VersionedStore` and `AtomicFile` in `AgentStore`; `PersistentDeviceRegistry` in `AgentServer` keeps the devices. A file from a newer app is left untouched and never overwritten.
- `Tests/AgentServerTests/Fixtures/devices.v<n>.json` keeps one signed file per released schema; each must keep loading.
- Writes are atomic: write a temporary file, `fsync`, rename.
- Before a migration the old file is copied to `Backups/<name>.v<schemaVersion>.<time>.json`; the last 3 are kept. After a migration the file is rewritten in the current schema.
- A file that fails to decode or verify is moved to `Quarantine/`, never overwritten. The Mac app shows what is affected and offers to restore a backup or pair again.
- CI runs migration tests from every released schema.

## 4.16 Version compatibility

Companion builds change rarely and may stay installed for a long time
(ADR-020), so the agent carries most of the compatibility burden.

- Protocol versions are integers. A new version is added only for breaking wire changes. New operations, new optional fields and new primitives are additive and don't change it.
- The agent supports every protocol version released in the previous 18 months, and at least the two previous versions.
- The companion supports its own version and the previous one, so updating the iPhone first still works with an older Mac app.
- `session.hello` carries the companion's protocol range, renderer level, supported primitives and locale.
- `CapabilityDescriptor.version` is the version of that operation's body. The agent answers in the version the companion supports.
- With no common version, the companion says which app to update ("Update MacBridge on your Mac" or "Update the iPhone app") and shows both versions.
- CI runs fixture tests for every supported companion version against the current agent.

As built: the agent's `conn.version_unsupported` error carries
`details` (`agentMin`, `agentMax`, `agentVersion`; `WireError.details` is
optional, so older builds ignore it), and the companion shows "Update this
app" or "Update MacBridge on your Mac" with both versions (`UpdateAdvice`).
`session.hello` lists the companion's renderer level and its 14
primitives. Each released companion leaves its frames in
`Packages/IntegrationTests/Tests/IntegrationTests/Compatibility/companion-<version>/`
(hello, capabilities, catalog, metrics subscription); `CompatibilityTests`
replays them over TLS against the current agent on every CI run. Add a
folder for each companion release; never edit an old one.

## 4.17 Mac session environment

| Situation | Agent behaviour | Companion shows |
|---|---|---|
| Several macOS users logged in (fast user switching) | Only the agent of the user at the screen listens, advertises and opens USB pipes. On `NSWorkspace.sessionDidResignActiveNotification` it sends `goodbye(userSwitched)`, closes its listeners and releases port 47800; on `sessionDidBecomeActiveNotification` it starts again | `MacUnavailable`: "This Mac is being used by another account" |
| Screen locked | Keeps serving. Operations with `allowedWhileLocked = false` return `auth.mac_locked`. Detection uses the `com.apple.screenIsLocked` / `screenIsUnlocked` distributed notifications (Tier 3, ADR-018); when the state is unknown, the agent assumes locked | "Unlock your Mac to use this" on affected controls |
| Mac going to sleep | On `NSWorkspace.willSleepNotification`, `goodbye(sleeping)` to every session | `MacUnavailable`: "Mac asleep"; reconnects when it reappears |
| Device connected, app hidden | `ProcessInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep)` while any session is open, so App Nap doesn't slow sampling; ended when the last session closes | Normal sampling |
| "Keep Mac awake while connected" (off by default, power adapter only) | Also holds `.idleSystemSleepDisabled` while connected | — |
| Restart, before login | The agent is a login item, so nothing runs until a user logs in. Remote wake is out of scope; a Bonjour Sleep Proxy may wake some Macs, but the product doesn't rely on it | `Failed` after 2 minutes; slow probe |
| Sharing paused from the menu | `goodbye(paused)`, listeners closed | `MacUnavailable`: "Sharing paused" |

As built: `MacSessionEnvironment` (AgentHost) reads these signals;
`AgentController` stops sharing with `goodbye(sleeping)` or
`goodbye(userSwitched)` and starts again on wake or when the user comes
back, doesn't start at all while another account is at the screen, and
holds the App Nap activity while any device is connected. The lock state
comes from the distributed notifications once one has arrived, otherwise
from the `CGSSessionScreenIsLocked` key, otherwise "locked". The S4
device runs are in the [test guide](13-Test-Guide.md) (1.22–1.24).

`allowedWhileLocked` defaults: on for `system.metrics.read`,
`processes.read`, `developer.status.read` and `media.control`; off for
`applications.launch`, `shortcuts.execute`, `processes.signal` and
automations started from a companion. The Mac user can change each one.
Scheduled automations owned by `localUser` are not affected.
