# 1. Product Concept

## 1.1 Vision

MacBridge turns an iPhone or iPad into a secure, customizable extension
of a Mac. It combines a live system dashboard, a remote control surface,
a developer companion, and a lightweight automation interface.

The experience should feel native to Apple platforms: responsive SwiftUI
interfaces, predictable system integration, clear permission boundaries,
and seamless device pairing.

## 1.2 Problem statement

Mac users often need to:

- Check system health without switching away from their current work.
- Trigger frequent Mac actions from a nearby device.
- Monitor long-running builds, tests, downloads, or development sessions.
- Keep a persistent control panel on an iPad or spare iPhone.
- Automate repetitive local workflows without depending on a cloud service.

Existing approaches are fragmented across menu-bar utilities,
remote-control applications, hardware macro pads, and browser
dashboards. Comparable open-source projects such as PhoneBox (see
[document 11](11-Reference-PhoneBox.md)) show the demand, but build their
panel as a shared web view and target Android first.

## 1.3 Value proposition

**MacBridge provides one secure, native control and observability
surface for a user's Mac.**

Core differentiators:

- Native SwiftUI companion applications, not a web view.
- Native macOS agent with OS-specific adapters.
- Local-first operation; no account or cloud required for core features.
- Per-device identities and per-device permissions, revocable individually.
- Extensible widget and capability model.
- Event-driven updates with adaptive sampling (a live stream, not polling).
- Wi-Fi first, with USB over a cable as an additional transport.

## 1.4 Personas and use cases

### Mac power user

- View CPU, memory pressure, storage, and network activity.
- Launch frequently used applications.
- Control volume and media playback.
- Build a custom dashboard for a desk-side iPad.

### Apple developer

- Observe Xcode build and test results.
- View simulator and device status where supported.
- Inspect Git working-tree summaries.
- Trigger approved development actions.
- Follow long-running tasks without keeping Xcode in front.

### Automation enthusiast

- Trigger predefined actions through local webhooks.
- Run scheduled or condition-based workflows while the Mac agent is active.
- Integrate with Home Assistant or other local systems through explicit adapters.

## 1.5 Product modules

| Module              | Capabilities                                                      |
|---------------------|-------------------------------------------------------------------|
| System Monitor      | CPU, memory, disk, network, battery and thermal state             |
| Process Manager     | Process summaries, application launch, approved process actions   |
| Control Deck        | Shortcuts, volume, media keys, predefined actions and macros      |
| Developer Dashboard | Xcode results, simulators, Git and coding-session integrations   |
| Automation          | Schedules, triggers, conditions, action sequences and webhooks    |
| Dashboard Builder   | Widgets, pages, layouts, presets and user-defined dashboards      |
| Device Manager      | Pairing, trusted devices, permissions, connection state           |
| Notifications       | Selected alerts and task-completion events                        |

Each capability is classified by the API it depends on (public,
documented tool, or undocumented) under
[ADR-018](adr/ADR-018-Undocumented-Interfaces.md). Only public-API
capabilities are on by default.

## 1.6 Product principles

1. **Native first:** SwiftUI and native frameworks are the default.
2. **Local first:** Core functions work on a trusted local connection.
3. **Secure by default:** No unauthenticated command endpoint.
4. **Capability based:** The companion can invoke only explicitly granted operations.
5. **Observable:** Connection, permission, and task states are visible.
6. **Efficient:** Sampling and streaming adapt to user activity and device constraints.
7. **Extensible:** New widgets and capabilities do not require rewriting the transport layer.
8. **Graceful degradation:** Unsupported metrics or OS features are reported as unavailable, not fabricated.
9. **Public APIs by default:** Anything undocumented is optional, isolated and labelled.
10. **Thin companion:** The iOS app is a stable native renderer; features ship with the Mac agent ([ADR-020](adr/ADR-020-Agent-Driven-Companion.md)).

## 1.7 Product boundaries

The Mac agent is authoritative for Mac state and command execution. The
companion owns presentation, dashboard configuration, and user
interaction. Shared protocol models describe messages and capabilities
without importing platform-specific UI or system APIs.

The iOS app is not a permanently running remote terminal. iOS background
execution is constrained; live dashboards operate while the app is in
the foreground, and the connection is closed cleanly when it is
suspended. Important background alerts may use supported notification
mechanisms in a later phase.

## 1.8 Success measures

Engineering targets, to be validated on representative hardware (an
M-series MacBook Air and an Intel Mac where supported; a recent iPhone
and an older supported iPhone):

| Measure | Target |
|---|---|
| Pairing time, normal local network | Under 60 seconds from QR display to first metric |
| Metric latency on local Wi-Fi | p95 under 1.5 s from capture to render |
| Agent idle overhead (no companion connected) | Under 0.5% average CPU, under 50 MB resident memory |
| Agent overhead, one companion, Balanced profile | Under 2% average CPU |
| Companion rendering during streaming | No dropped frames at 60 Hz on the dashboard |
| Reconnection after a short Wi-Fi drop | Live data again within 5 s of the network returning |
| Duplicate commands after reconnect | Zero (verified by tests) |
| Commands accepted without authenticated, authorized session | Zero (verified by tests) |

These are targets, not guarantees across every network or Mac model.
