# 3. High-Level Design (HLD)

## 3.1 System context

```mermaid
flowchart LR
    subgraph Companion["iPhone / iPad"]
        UI["Native flows + Renderer"]
        APP["Use Cases + Connection State Machine"]
        CLIENT["Bridge Client"]
        STORE["Catalog + Dashboard Cache / Keychain"]
        USBL["USB Link (loopback listener)"]
        UI --> APP
        APP --> CLIENT
        APP --> STORE
        CLIENT --> USBL
    end

    subgraph Mac["Mac (menu-bar app)"]
        SERVER["Listener + Session Manager"]
        AUTH["Device Registry + Authorization"]
        ROUTER["Operation Router"]
        MON["Monitoring Engine"]
        CMD["Capability Engine"]
        AUTO["Automation Engine"]
        HOOK["Webhook Listener (optional)"]
        CAT["Widget Catalog + Dashboards"]
        NET["Trusted-Network Monitor"]
        MUX["usbmuxd Client"]
        AUDIT["Audit Log"]
        ADAPTER["macOS Adapters"]
        SERVER --> AUTH
        AUTH --> ROUTER
        ROUTER --> MON
        ROUTER --> CMD
        ROUTER --> AUTO
        HOOK --> AUTO
        AUTO --> AUTH
        AUTO --> CMD
        ROUTER --> AUDIT
        AUTH --> AUDIT
        AUTO --> AUDIT
        HOOK --> AUDIT
        ROUTER --> CAT
        NET --> SERVER
        MON --> ADAPTER
        CMD --> ADAPTER
        MUX --> SERVER
    end

    CLIENT <-->|"mutual TLS over Wi-Fi"| SERVER
    USBL <-.->|"same TLS session over USB cable"| MUX
    ADAPTER --> OS["macOS frameworks"]
```

The automation engine goes back through authorization before it runs a
capability; it never calls the capability engine with elevated rights.

The router wraps every handler in an audit layer, and the device
registry and webhook listener write to the same audit sink. The
companion's feature screens come from the widget catalog and dashboards
on the Mac ([ADR-020](adr/ADR-020-Agent-Driven-Companion.md)); the
companion itself keeps only the flows that must not be defined remotely.
The trusted-network monitor decides on which interfaces the listener
runs ([ADR-019](adr/ADR-019-Trusted-Networks.md)).

## 3.2 Logical components

### Companion application

- Native flows that stay in the app: onboarding, pairing, trusted-Mac list, "identity changed" screen, confirmation sheet, permission explanations, diagnostics.
- Renderer: draws agent-defined widgets, screens and dashboards with a fixed set of SwiftUI primitives ([ADR-020](adr/ADR-020-Agent-Driven-Companion.md)). It does not own widget kinds or dashboard definitions.
- Use-case orchestration and the single connection state machine.
- Bridge client (framed TLS session, request tracking, subscriptions).
- USB link: a loopback listener the Mac dials into over the cable.
- Offline cache of the catalog and dashboards per paired Mac; local preferences.
- Keychain-backed device identity and pinned agent keys.

### Shared packages

- Versioned message envelope and operation registry.
- Request, response and event models.
- Capability and permission identifiers.
- Error taxonomy.
- Framing, TLS configuration and identity pinning.
- Serialization and compatibility tests.

### macOS agent

- Service lifecycle, listener, and Bonjour publication.
- Pairing, device registry and session authentication.
- Authorization policy and audit log.
- Operation routing.
- Monitoring, capability, and automation engines.
- Optional webhook listener (separate port, separate policy).
- usbmuxd client for USB (Developer ID builds).
- Trusted-network monitor ([ADR-019](adr/ADR-019-Trusted-Networks.md)).
- Widget catalog and dashboard store: the source of the companion's feature UI.
- Session environment: active user, locked screen, sleep, App Nap (4.17).
- Structured logging and configuration.

### macOS adapters

Each adapter declares its API tier (public, documented tool,
undocumented) under [ADR-018](adr/ADR-018-Undocumented-Interfaces.md).

- System metrics (Mach host statistics, sysctl, IOKit power sources).
- Processes and applications (libproc, `NSWorkspace`).
- Audio and media (CoreAudio, media-key events, Apple Events).
- Shortcuts (`/usr/bin/shortcuts`).
- Developer tools (`xcresulttool`, `simctl`, `git`).
- Notifications (`UserNotifications`).
- Experimental sensors (SMC, IOAccelerator), off by default.

## 3.3 Repository layout

```text
MacBridge/
├── project.yml                  # XcodeGen definition; the .xcodeproj is generated, not committed
├── Apps/
│   ├── MacBridge-macOS/         # Menu-bar app: onboarding, settings, pairing approval, agent host, composition root
│   └── MacBridge-iOS/           # Universal iPhone/iPad app
├── Packages/
│   ├── BridgeProtocol/          # shared
│   ├── BridgeCore/              # shared
│   ├── BridgeDesign/            # shared: design system of both apps
│   ├── BridgeSecurity/          # shared
│   ├── BridgeTransport/         # shared
│   ├── BridgeDiscovery/         # shared
│   ├── BridgeTestSupport/       # shared, test-only
│   ├── AgentRuntime/            # agent only: protocols shared by agent packages
│   ├── AgentServer/             # agent only
│   ├── AgentHost/               # agent only: the Mac app's controller (testable without UI)
│   ├── AgentMonitoring/         # agent only
│   ├── AgentCapabilities/       # agent only
│   ├── AgentAutomation/         # agent only
│   ├── AgentUSB/                # agent only
│   ├── AgentStore/              # agent only
│   ├── AgentCatalog/            # agent only
│   ├── CompanionRenderer/       # companion only
│   ├── CompanionStore/          # companion only
│   ├── CompanionSession/        # companion only
│   ├── CompanionHost/           # companion only: the app's controller (testable without UI)
│   └── IntegrationTests/        # tests only: the one place agent and companion code meet
└── docs/
```

The `Agent*` and `Companion*` prefixes make the dependency direction
visible in every import.

## 3.4 Packages and who uses them

| Package | Contents | Agent | Companion | May import |
|---|---|:-:|:-:|---|
| BridgeProtocol | Envelope, operation IDs, payload models, UI definition models (4.14), error codes, codec | ✓ | ✓ | Foundation |
| BridgeCore | Domain models, provider protocols (`MetricsProviding` …), connection state machine, failover and backoff policies | ✓ | ✓ | Foundation, BridgeProtocol |
| BridgeDesign | Design tokens (colours, spacing, corners), app colours, glass buttons. The one shared package with UI: only the apps and CompanionRenderer use it | ✓ | ✓ | SwiftUI, UIKit and AppKit (dynamic colours) |
| BridgeSecurity | Key generation, SPKI pinning, comparison code, pairing payload, Keychain wrapper | ✓ | ✓ | Foundation, CryptoKit, Security, swift-certificates |
| BridgeTransport | `NWProtocolFramer` framing, TLS options, Wi-Fi transport, companion USB link | ✓ | ✓ | Network, Security, CryptoKit, BridgeProtocol, BridgeSecurity |
| BridgeDiscovery | Bonjour browser and advertiser | ✓ | ✓ | Network |
| BridgeTestSupport | Fakes, fixed clock, simulated agent | tests | tests | All shared packages |
| AgentRuntime | `OperationHandler`, `AuditSink`, `SessionEnvironment` protocols (4.4) | ✓ | | BridgeProtocol, BridgeCore |
| AgentServer | Sessions, router with audit layer, device registry, authorization, trusted networks, session environment | ✓ | | Shared packages, AgentRuntime, AgentStore, Network, Security, CryptoKit, AppKit, CoreGraphics, IOKit (session environment, hardware UUID) |
| AgentHost | The Mac app's controller: identity and hardware binding, stores, server life cycle, pairing window, approvals, device list, QR code | ✓ | | BridgeProtocol, BridgeCore, BridgeSecurity, AgentRuntime, AgentStore, AgentServer, CoreImage, IOKit |
| AgentMonitoring | macOS metric adapters, sampler, coalescing | ✓ | | BridgeProtocol, BridgeCore, AgentRuntime, IOKit, AppKit (volume mount notifications), CoreFoundation (power source run loop) |
| AgentCapabilities | Launch, audio, media keys, Shortcuts, developer tools | ✓ | | BridgeProtocol, BridgeCore, AgentRuntime, AppKit, CoreAudio, CoreGraphics, ApplicationServices, IOKit (sleep assertions), IOBluetooth and CoreBluetooth (Bluetooth widget) |
| AgentAutomation | Triggers, conditions, runner, manual macros, webhook listener | ✓ | | BridgeProtocol, BridgeCore, AgentRuntime, Network, CryptoKit |
| AgentUSB | usbmuxd client and pipe management | ✓ | | Network, CryptoKit, BridgeSecurity |
| AgentStore | Paired devices, grants, automations, dashboards, trusted networks, audit files; schema versions and migrations (4.15) | ✓ | | CryptoKit, Security |
| AgentCatalog | Widget catalog, widget kinds and configuration schemas, dashboards, renderer-level fallbacks | ✓ | | BridgeProtocol, BridgeCore, AgentRuntime, AgentStore |
| CompanionRenderer | Primitive views, binding resolver, layout of agent-defined dashboards | | ✓ | SwiftUI, Charts, UIKit and AppKit (images), BridgeProtocol, BridgeCore, BridgeDesign |
| CompanionStore | Catalog and dashboard cache per Mac, local preferences | | ✓ | BridgeProtocol, BridgeCore |
| CompanionSession | Pairing client and the live session driver (runs `ConnectionMachine` over `BridgeTLS`) | | ✓ | BridgeProtocol, BridgeCore, BridgeSecurity, BridgeTransport, Network, Security |
| CompanionHost | The companion app's controller: pairing from a scanned or pasted link, screens I1–I8 from the connection state, discovery, credentials | | ✓ | BridgeProtocol, BridgeCore, BridgeSecurity, BridgeDiscovery, CompanionSession, CompanionRenderer, CompanionStore, Network, OSLog, CoreGraphics (resize geometry) |
| IntegrationTests | End-to-end tests only: agent and companion in one process over TLS on loopback | tests | tests | Shared packages, AgentServer, CompanionSession |

Foundation, Darwin, Dispatch, `os`, Observation and Synchronization are
allowed everywhere. The table is enforced from
`scripts/dependency-rules.json`; change both together.

Rules, checked in CI by a script that reads each `Package.swift` **and the
`import` lines of every source file** (framework imports such as AppKit
never appear in `Package.swift`):

- Shared packages never import SwiftUI, AppKit, UIKit or IOKit. `BridgeDesign` is the exception (kind `ui` in the rules): the design system of both apps.
- `Agent*` packages never import `Companion*` packages, and the reverse.
- Provider protocols live in `BridgeCore`; implementations live in `Agent*`.
- Shared packages build and test with `swift test` on macOS, with no simulator or device.
- Feature packages (`AgentMonitoring`, `AgentCapabilities`, `AgentAutomation`, `AgentCatalog`) depend on `AgentRuntime`, never on `AgentServer` or on each other. `AgentServer` imports no feature package.
- The Mac app target is the composition root: it creates the handlers and registers them with the router at startup.
- The router wraps every handler in its audit layer, so no feature writes audit entries by hand.

### Third-party dependencies

| Package | Used by | Why |
|---|---|---|
| swift-certificates (brings swift-asn1 and swift-crypto) | BridgeSecurity | Self-signed X.509 certificates (ADR-013) |

- Versions are pinned exactly and `Package.resolved` is committed.
- A new dependency needs a decision-log entry with licence, maintenance status and the reason no Apple framework fits.
- Shared packages take no third-party dependency other than swift-certificates.

## 3.5 Communication model

One long-lived, mutually authenticated session per companion carries
everything. Message kinds:

- **Request:** the client asks the agent to perform an operation (`op`).
- **Response:** the result or error for one request, correlated by ID.
- **Event:** state changes or metric samples on a subscription stream.
- **Cancel:** the client stops an in-flight request or a subscription.
- **Heartbeat:** liveness, round-trip time and the agent's clock.
- **Goodbye:** planned close (agent quitting, Mac sleeping, app backgrounding).

Event-driven updates are preferred for state changes. Periodic sampling
is used only for metrics that need it. The wire format is defined in
[ADR-014](adr/ADR-014-Wire-Protocol.md) and [section 4.2](04-Low-Level-Design.md#42-message-envelope).

## 3.6 Transport strategy

```text
BridgeTransport          // one framed, bidirectional byte stream
├── WiFiTransport        // NWConnection to the agent's TLS listener
└── USBTransport         // TLS over a usbmuxd pipe the Mac opened into the app
TransportSelector        // picks USB when available, otherwise Wi-Fi
```

Discovery and authentication are separate concerns. Bonjour tells the
client where an agent may be; only the pinned TLS identity proves which
agent it is. The USB path carries the same TLS session, so it adds no
new trust. Details: [document 7](07-Connectivity-and-USB.md).

## 3.7 Deployment model

See [ADR-015](adr/ADR-015-Mac-App-Structure-and-Distribution.md).

- The Mac side is one menu-bar app (`LSUIElement`), distributed with Developer ID and notarization.
- The agent runs inside that app's process for the first release, launched at login with `SMAppService.mainApp`. Its code lives in the `Agent*` packages so it can move into a helper later without a rewrite.
- Privacy permissions (Accessibility, Automation, Local Network) are therefore attributed to the app the user sees.
- No privileged daemon and no system extension.
- No local HTTP settings page: settings are native SwiftUI windows, so there is no localhost web surface to protect.
- The iOS/iPadOS app is distributed outside the App Store; the signing and install channel is an open decision ([10.3](10-Risks-and-Decision-Log.md#103-open-decisions)). It changes rarely, because features ship with the Mac app ([ADR-020](adr/ADR-020-Agent-Driven-Companion.md)).
- The iOS/iPadOS app connects on demand and shows foreground live state.
- Mac updates: no in-app updater; a new version replaces the app from the notarized zip on GitHub Releases (ADR-015).

## 3.8 Architectural quality attributes

- Modularity: features can be added without modifying transport internals.
- Security: every command passes authentication and authorization; automation re-checks authorization.
- Performance: metrics have sampling policies, shared samplers and bounded queues.
- Compatibility: protocol version and capability negotiation.
- Resilience: reconnect, cancellation, timeouts, idempotency and planned-close messages.
- Testability: adapters can be replaced with deterministic fakes; core logic runs under `swift test`.
- Evolvability: features ship with the Mac agent; the companion's renderer changes rarely (ADR-020).
