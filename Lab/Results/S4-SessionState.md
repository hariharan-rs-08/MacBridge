# S4: Active user, locked screen and sleep

> Now part of the MacBridgeLab package, see [`Lab/README.md`](../README.md). Commands written `mblab …` run the lab tool: `xcrun swift run --package-path Lab mblab …` from the repository root. Names were updated when the spikes were merged; the findings are as recorded.

- **Question:** Can the agent tell, quickly and reliably, (a) whether its user is the one at the screen (fast user switching), (b) whether the screen is locked, and (c) when the Mac is about to sleep? Which signals arrive first, and is "assume locked when unknown" workable? (docs 4.17, R-30, R-32)
- **Status:** Tool works and reads the initial state (2026-12-13). Event scenarios **pending** (need a person at the Mac and a second macOS account).

## Method

`mblab session` logs, with millisecond timestamps:

| Source | API | Tier (ADR-018) |
|---|---|---|
| `[workspace]` | `NSWorkspace` session became/resigned active, will sleep/did wake, screens sleep/wake | 1 (public) |
| `[distributed]` | `com.apple.screenIsLocked` / `com.apple.screenIsUnlocked` | 3 (undocumented) |
| `[cgsession]` | `CGSessionCopyCurrentDictionary`, polled every 250 ms: `kCGSessionOnConsoleKey` (public) and `CGSSessionScreenIsLocked` (undocumented key) | 1 / 3 |

Each event line also prints the `CGSession` state at that moment, so the two lock signals can be compared.

## Results

| Scenario | Expected signal | Arrived | Delay vs. other sources | Notes |
|---|---|---|---|---|
| Start, unlocked, this user on console | cgsession initial state | **yes**: `onConsole=true locked=false` | – | MacBook, macOS 26.7.3 |
| Lock (Ctrl-Cmd-Q) | distributed + cgsession locked=true | pending | | |
| Unlock | distributed + cgsession locked=false | pending | | |
| Display sleeps (locks if "require password" is immediate) | workspace screens did sleep | pending | | |
| Mac sleeps and wakes | workspace will sleep / did wake | pending | | |
| Switch to another account | workspace resigned active; cgsession onConsole=false | pending | | needs a second account |
| Switch back | workspace became active; onConsole=true | pending | | |

## Steps for you

1. `mblab session`.
2. With it running: lock and unlock; wait for the display to sleep and wake it; sleep the Mac (Apple menu > Sleep) and wake it; then switch to a second account from the menu bar's user menu and back. (System Settings > Users & Groups can add a standard test account; fast user switching must be on in Control Center settings.)
3. Press Ctrl-C and send the output. User names appear in it; remove them if you like.

## Decision

Pending. If the distributed lock notifications or the `CGSession` lock key prove unreliable on macOS 26, the agent uses "assume locked when unknown" (4.17) and only the public `onConsole` key and `NSWorkspace` session notifications for the active-user rule.
