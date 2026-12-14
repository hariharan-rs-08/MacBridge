# MacBridge

**A native Apple ecosystem companion for monitoring, controlling, and
extending your Mac.**

MacBridge consists of a native macOS host agent and native iPhone/iPad
companion applications. It provides live system insights, remote
controls, customizable dashboards, developer workflows, and automation
through a secure local connection.

## Project decisions

| Decision         | Baseline                                                        |
|------------------|-----------------------------------------------------------------|
| Product name     | MacBridge (working name)                                        |
| Platforms        | macOS 15+, iOS 18+, iPadOS 18+ (ADR-015)                        |
| Mac agent        | Native Swift, menu-bar app, Developer ID + notarization         |
| Companion apps   | One universal SwiftUI app; a stable renderer for features the Mac agent defines (ADR-020) |
| Distribution     | Outside the App Store on both platforms; iOS install channel to be chosen |
| Connectivity     | Wi-Fi on trusted networks only (ADR-019); USB via usbmuxd       |
| Trust model      | QR pairing, Mac-side approval, per-device mutual TLS identities |
| Wire protocol    | Length-prefixed JSON frames over TLS (Network.framework)        |
| Architecture     | Modular, protocol-oriented, event-driven                        |
| Cloud dependency | None for core local operation                                   |

## Documentation map

1. [Product concept](docs/01-Product-Concept.md)
2. [Product requirements](docs/02-Requirements.md)
3. [High-level design](docs/03-High-Level-Design.md)
4. [Low-level design](docs/04-Low-Level-Design.md)
5. [Data flows](docs/05-Data-Flow.md)
6. [Security architecture](docs/06-Security-Architecture.md)
7. [Connectivity and USB](docs/07-Connectivity-and-USB.md)
8. [Implementation roadmap](docs/08-Implementation-Roadmap.md)
9. [Testing and quality strategy](docs/09-Testing-and-Quality.md)
10. [Risks and decision log](docs/10-Risks-and-Decision-Log.md)
11. [Reference: lessons from PhoneBox](docs/11-Reference-PhoneBox.md)
12. [Architecture decision records](docs/adr/)

## Working with the code

```text
scripts/bootstrap.sh            # generate MacBridge.xcodeproj from project.yml (needs XcodeGen)
scripts/test-all.sh             # swift test in every package
scripts/check-dependencies.py   # package rules from docs section 3.4
```

For device builds, copy `Config/Signing.local.xcconfig.example` to
`Config/Signing.local.xcconfig` and set your team. The Phase 0 spikes S1–S7
live in one package, `Lab/` (MacBridgeLab): one command-line tool, `mblab`, three
small apps, and each spike's result in `Lab/Results/`. See `Lab/README.md`.

## Recommended first milestone

Build a vertical slice before implementing every feature:

1. Launch the macOS agent.
2. Advertise it over Bonjour.
3. Discover it from an iPhone simulator or physical iPhone.
4. Pair through the QR flow with Mac-side approval ([ADR-013](docs/adr/ADR-013-Pairing-and-Device-Identity.md)).
5. Establish a mutually authenticated TLS session.
6. Stream a small, typed system-metrics event.
7. Render it in a native SwiftUI dashboard.
8. Reconnect safely after network interruption.

This validates the most important architectural boundary early.

## Non-goals for the first release

- Remote access over the public internet.
- Arbitrary shell execution from the companion.
- Kernel extensions or privileged system modifications.
- Guaranteed collection of every hardware metric on every Mac.
- Guaranteed background connectivity while the iOS app is suspended.
- Any App Store build, Mac or iOS (the Mac sandbox also blocks USB, input events and several adapters; see ADR-015).
- System-wide "Now Playing" metadata (private API only; see ADR-017).

## Status

Architecture baseline, revision 3. Revision 3 adds trusted networks
(ADR-019), the agent-driven companion (ADR-020), optional iCloud alerts
(ADR-021), distribution outside the App Store, and the fixes from the
second review. Revision 2 closed the design gaps
found in the first review and adds evidence from the open-source
[PhoneBox](https://github.com/ersinkoc/phonebox) project, whose iOS
companion has shipped pinned-certificate pairing and USB over usbmuxd
on a real iPhone. Items marked **Proposed** still need a spike or a
product decision before implementation.

**Phase 0 is complete** (13 Dec 2026), with four items carried into
Phase 1: see the [Phase 0 review](docs/12-Phase-0-Review.md). The UX
flows are drafted for review in [docs/ux/phase-0-flows.md](docs/ux/phase-0-flows.md).
**Phase 1 is complete** (13 Dec 2026) in code and automated tests: the
Mac menu-bar app and the iPhone/iPad app pair, connect over mutual TLS on
trusted networks, and show live CPU, memory, network, disk and battery
widgets defined by the Mac. See the [Phase 1 review](docs/14-Phase-1-Review.md).
Real-device checks are collected in the [test guide](docs/13-Test-Guide.md)
for the end-of-project test pass.
