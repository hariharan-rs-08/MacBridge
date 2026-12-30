# ADR-018: Policy for Undocumented Interfaces

- **Status:** Accepted
- **Date:** 2026-12-10

## Context

Several useful features have no public API: temperatures and fan
speeds (SMC keys), GPU statistics (IOAccelerator properties), USB
(usbmuxd protocol), system-wide Now Playing (MediaRemote). PhoneBox uses
all of them. Revision 1 said only "avoid private APIs", which gives no
rule for the grey areas.

## Decision

Every adapter declares one tier, reported in its `CapabilityDescriptor.apiTier`.

| Tier | Meaning | Rules |
|---|---|---|
| 1. Public API | Documented Apple frameworks | Default on |
| 2. Documented tool | Apple or third-party command-line tools with documented output (`xcresulttool`, `simctl --json`, `shortcuts`, `git`) | Default on when the feature is enabled; parse structured output only; absolute paths, fixed arguments, timeouts; check the tool version |
| 3. Undocumented interface | Stable but undocumented protocols or keys, reached without private frameworks (usbmuxd, SMC keys, IOAccelerator properties) | Needs a risk record (an ADR); isolated adapter; fails to `unsupported`, never crashes; labelled "Experimental" in the UI and off by default, unless the ADR says otherwise |
| 4. Private framework or OS workaround | Private frameworks, `dlopen` of private symbols, hosting code in Apple binaries to bypass a restriction | Not allowed |

## Current classification

| Interface | Tier | Status |
|---|---|---|
| Mach host statistics, sysctl, libproc, IOKit power sources, `ProcessInfo.thermalState` | 1 | Default |
| CoreAudio, media-key events, Apple Events | 1 | Default (with macOS permissions) |
| `xcresulttool`, `simctl`, `shortcuts`, `git` | 2 | Default when the feature is enabled |
| usbmuxd protocol | 3 | Accepted in ADR-016; on in Developer ID builds |
| SMC temperature and fan keys | 3 | Experimental, off by default |
| IOAccelerator GPU statistics | 3 | Experimental, off by default |
| BSD routing table for the router address (ADR-019) | 1 | Default |
| `com.apple.screenIsLocked` / `screenIsUnlocked` notifications (4.17) | 3 | Default on (needed for the locked-screen policy); assumes locked on failure |
| Xcode DerivedData activity logs | 3 | Not planned |
| MediaRemote | 4 | Not allowed (ADR-017) |

## Consequences

- The default product uses only Tier 1 and Tier 2, so an OS update is unlikely to break it silently.
- Experimental adapters are tested on every macOS beta; a failure turns the capability `unsupported`, it does not block a release.
- Every new adapter's review states its tier.

## Security and privacy

- Tier 3 adapters run with the same least-privilege rules and input limits as others.
- No tier allows elevated privileges or bypassing TCC.

## Risk records (as built)

| Interface | Tier | Used for | If it breaks |
|---|---|---|---|
| `xcrun xcresulttool get test-results summary` | 2 (documented tool) | Developer dashboard: test results | Results row shows nothing; other integrations unaffected (timeout 15 s) |
| `xcrun simctl list devices --json`, `boot`, `shutdown` | 2 | Developer dashboard: simulators | "Simulators unavailable"; actions refused |
| `devices://device/open?id=<UDID>` (Device Hub, Xcode 27), `-CurrentDeviceUDID` (Simulator app, up to Xcode 26), through `/usr/bin/open` | 3 | Showing a simulator started from the iPhone | The simulator runs without a window; the action still succeeds and the log says why |
| `/usr/bin/git` (read-only subcommands, hardened flags) | 2 | Developer dashboard: repositories | Row shows "couldn't be read"; risky repository config refused before running (R-31) |
| `/usr/bin/shortcuts list`, `run` | 2 | Shortcuts | Shortcut reports failure; list empty |
| `libproc` (`proc_listallpids`, `proc_pidinfo`) | 1 | Running builds | Empty list |
| Apple Events to Music and Spotify (fixed scripts) | 1 | Per-app media | `osPermissionRequired` (Automation) or `unsupported` |
| `com.apple.screenIsLocked` / `screenIsUnlocked`, `CGSSessionScreenIsLocked` | 3 | Locked-screen policy | Unknown state counts as locked (4.17) |
| `SACLockScreenImmediate` (login.framework) | 3 | Mac Lock: locking the screen | Falls back to `pmset displaysleepnow`, which locks when the Mac asks for its password immediately |
| `NET_RT_FLAGS` / `RTF_LLINFO` routing table | 1 (BSD) | Trusted-network fingerprint | "Less certain" fingerprint (ADR-019) |

