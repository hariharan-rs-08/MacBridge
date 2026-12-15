# ADR-015: Mac App Structure, Distribution and OS Baseline

- **Status:** Accepted (2026-12-12, Phase 0)
- **Date:** 2026-12-10
- **Refines:** ADR-012 (user-level Mac agent)

## Context

Three open decisions depend on each other:

- Whether the agent runs inside the Mac app or as a separate helper.
- Mac App Store or Developer ID distribution.
- Minimum OS versions.

Several planned capabilities do not work, or work only with temporary
exceptions, inside the App Sandbox: connecting to `/var/run/usbmuxd`
(USB), Accessibility-based input events (media keys, shortcuts),
broad Apple Events, and running `xcrun`, `git` and `shortcuts`.

## Options considered

**Structure**

1. **One menu-bar app that hosts the agent.** Launched at login with `SMAppService.mainApp`. Privacy permissions belong to the app the user sees.
2. App plus a bundled LaunchAgent (`SMAppService.agent`) talking over XPC. The agent survives UI crashes, but TCC prompts name the helper, which confuses users (PhoneBox users must find "PhoneBoxAgent" in Accessibility settings).
3. Privileged daemon. Rejected: no feature needs root.

**Distribution**

1. **Developer ID, notarized, hardened runtime.** All features possible.
2. Mac App Store. Sandbox blocks USB and input events; would ship a reduced product.
3. Both. Doubles the release and test matrix now.

## Decision

- **Structure:** option 1. The agent's code lives in `Agent*` packages with no dependency on the app target, so moving it into a helper later is a packaging change.
- **Distribution:** Developer ID with notarization and hardened runtime. Entitlement: `com.apple.security.automation.apple-events`. No in-app updater: new versions are installed from the notarized zip on GitHub Releases (Sparkle dropped 2026-12-15, decision log).
- **iOS distribution:** not the App Store. The signing and install channel is an open decision ([10.3](../10-Risks-and-Decision-Log.md#103-open-decisions)). Builds expire and are installed outside the store (R-24, R-25), so the companion is kept thin and features ship with the Mac app ([ADR-020](ADR-020-Agent-Driven-Companion.md)).
- **OS baseline:** macOS 15 Sequoia or later; iOS and iPadOS 18 or later. iOS 18 runs on the same iPhones as iOS 17 (XS/XR and later), and every supported Mac applies Local Network privacy, so there is one code path. Both provide the Observation framework (`@Observable`), current Swift Charts and `SMAppService`.

## Consequences

- Quitting the menu-bar app stops the agent. The menu shows "Pause sharing" for a temporary stop and "Quit" for a full stop.
- A crash in UI code stops the agent too; crash-free UI code is part of the release bar.
- No App Store presence on either platform (risk R-23). A sandboxed, reduced edition can be reconsidered later; the capability model already reports missing features as `unsupported`.
- Older devices (those that can't run iOS 18, for example iPhone X and iPhone 8) are not supported. PhoneBox supports iOS 15 at the cost of web-view compatibility work; a native SwiftUI app benefits more from the newer baseline.

## Security and privacy

- Hardened runtime and notarization protect the agent binary.
- No root privileges; no system extension.
- Permissions are requested only when the user enables a feature that needs them.
