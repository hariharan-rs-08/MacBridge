# 5. Data Flow

## 5.1 Agent discovery

```mermaid
sequenceDiagram
    participant C as Companion
    participant B as Bonjour browser
    participant M as Mac agent
    C->>B: Browse _macbridge._tcp
    B-->>C: Service name, TXT record (agentID, protocol range)
    C->>C: Match agentID against paired Macs
    C->>M: Connect (pinned TLS if paired)
    Note over C,M: Discovery is not authentication. TXT data is a hint only.
```

The TXT record carries `agentID` (so the companion can mark a result as
"paired") and the supported protocol range. It never carries keys,
codes or user data. As built (`BridgeDiscovery`): keys `v` (record
version, `1`), `id` (agent ID) and `pv` (`min-max`); records that don't
parse are ignored. A paired Mac's session tries the Bonjour endpoint first
and the stored addresses after it; seeing the Mac on Bonjour skips any
retry wait.

macOS Local Network privacy hides browse results from unsigned
command-line processes (found while building; `dns-sd` and resolution of a
known service name still work). The automated test therefore connects
through the agent's service by name, and browsing is checked in the apps
([test guide](13-Test-Guide.md) 1.6).

The agent advertises only on trusted networks
([ADR-019](adr/ADR-019-Trusted-Networks.md)). On other networks nothing
is published; the companion can still use USB, and otherwise shows the
"Sharing paused on this network" hint.

## 5.2 Pairing

Full design: [ADR-013](adr/ADR-013-Pairing-and-Device-Identity.md).

```mermaid
sequenceDiagram
    participant U as Mac user
    participant A as Mac agent
    participant C as Companion
    U->>A: "Pair a device"
    A->>A: New one-time code (128 bits, 5 min, single use)
    A-->>U: QR: agent name, hosts, port, agent SPKI fingerprint, code
    U->>C: Scan QR (or paste link)
    C->>C: Generate device key pair + self-signed certificate (Keychain)
    C->>A: TLS: server pinned to fingerprint from QR, client presents new device cert
    C->>A: pair.claim {code, device name, platform, model}
    A->>A: Check code; take device key from TLS; compute comparison code
    A-->>U: Approval prompt: device name, platform, comparison code
    A-->>C: PairPending {comparison code}
    C-->>U: Shows the same comparison code
    C->>A: pair.result (waits for approval)
    U->>A: Approve (codes match)
    A->>A: Store device record (SPKI, grants, usbLinkKey)
    A-->>C: PairResult {agentID, deviceID, grants, usbLinkKey}
    C->>C: Store agent pin, deviceID, usbLinkKey in Keychain
    C->>A: Reconnect with mutual TLS, session.hello
```

If the user rejects, the 2-minute approval window passes, or the
comparison codes differ, nothing is stored on either side.

## 5.3 Live metrics

```mermaid
sequenceDiagram
    participant UI as SwiftUI dashboard
    participant UC as SubscribeToMetrics
    participant T as Bridge client
    participant R as Agent router
    participant S as Shared sampler
    UI->>UC: Subscribe(groups, profile)
    UC->>T: request metrics.subscribe
    T->>R: frame
    R->>S: Add demand (session, groups, profile)
    R-->>T: response {stream ID} + first snapshot
    loop Each sampling interval
        S-->>R: Snapshot
        R-->>T: event {stream, seq}
        T-->>UC: Decoded snapshot
        UC-->>UI: Update state, freshness
    end
    UI->>UC: Disappear
    UC->>T: cancel {re: request ID}
    T->>R: frame
    R->>S: Remove demand (stops sampling if no one else needs it)
```

## 5.4 Remote command

```mermaid
sequenceDiagram
    participant UI as Companion UI
    participant UC as Command use case
    participant A as Agent router
    participant P as Authorization
    participant I as Idempotency cache
    participant X as Capability adapter
    UI->>UC: User taps action
    UC->>A: request {op, idem, deadline}
    A->>P: authorize(device, op)
    alt Denied
        P-->>A: deny(reason)
        A-->>UC: error auth.permission_not_granted
        UC-->>UI: Explain how to grant it on the Mac
    else Allowed
        A->>I: Seen idem?
        alt Already ran
            I-->>A: Stored result
        else New
            A->>X: Execute validated operation
            X-->>A: Result
            A->>I: Store result
        end
        A-->>UC: response
        UC-->>UI: Show result
    end
```

## 5.5 Reconnection and recovery

1. Transport reports loss, or 3 heartbeats (30 s) are missed.
2. State machine moves to `Reconnecting`; the UI keeps the last data with a "last updated" time.
3. Backoff 0.5 s doubling to 30 s with full jitter; a network path change or USB link skips the wait.
4. Re-establish the transport (USB if available, else Wi-Fi) and repeat mutual TLS.
5. `session.hello`: negotiate version, receive capabilities and the agent's `instanceID`.
6. Re-subscribe to every stream the UI still shows; each first event is a full snapshot.
7. Pending commands follow the retry rule in [4.7](04-Low-Level-Design.md#47-command-execution-pipeline-agent): resend with the same `idem` only when `instanceID` is unchanged.
8. After 2 minutes without success, move to `Failed`, with manual retry and a slow probe.

## 5.6 Automation flow

```mermaid
flowchart TD
    T["Trigger: schedule / Mac event / webhook"] --> E{"Automation enabled and owner still valid?"}
    E -- No --> S["Record skipped (reason)"]
    E -- Yes --> C["Evaluate conditions"]
    C --> M{"Conditions met?"}
    M -- No --> S
    M -- Yes --> L["For each step"]
    L --> Z{"Authorize step as owner, with unattended grant"}
    Z -- Denied --> F["Stop; record failure"]
    Z -- Allowed --> X["Run step through capability engine (timeout)"]
    X --> L
    X --> R["Record outcome + audit"]
    R --> N["Notify if configured"]
```

Authorization is checked for every step at run time, with the owner's
current grants, not the grants at the time the automation was saved.

## 5.7 Data classification

| Data | Examples | Handling |
|---|---|---|
| Public discovery metadata | Agent name, service type, agentID, protocol range | Advertised only on trusted networks (ADR-019) |
| Operational telemetry | CPU, memory, network rates | Encrypted in transit; not stored on the companion beyond the session |
| Device identity | Device ID, device certificate, agent SPKI pin | Keychain (companion), protected container (Mac) |
| Private keys | Device key, agent key | Keychain only, this device only, never exported or logged |
| One-time pairing code | QR payload | Memory only, 5 minutes, single use |
| Commands | Launch app, media key | Authenticated, authorized, audited |
| User configuration | Dashboards, preferences | Dashboards stored on the Mac and cached on companions; export never includes keys |
| UI definitions | Widget catalog | Sent by the agent over the authenticated session; data only (ADR-020) |
| Network fingerprints | Salted hashes of trusted networks | Mac only; never sent to companions |
| Diagnostics | Versions, connection history, redacted logs | Created only on request; shared by the user |
| Webhook secrets | Per-webhook signing key | Mac Keychain; shown once at creation |
| Audit data | Device, operation, outcome, time | Redacted; local; 30 days |
