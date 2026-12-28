# 13. End-of-project test guide

The build runs to the end without review stops; this guide collects
everything that automated tests can't cover (real devices, macOS
permission prompts, a cable, a second Mac). Each phase adds a section.

## How to report a bug

1. Note what you did, what you expected and what happened.
2. Export diagnostics from both apps: Mac menu > Export Diagnostics…;
   iPhone Settings (gear) > Prepare Diagnostics > Share Diagnostics.
   Exports contain no keys, pairing links, device names or full
   addresses (IPs keep only their last part).
3. Open an issue in the repository with both files attached.

## Reading the logs

Both apps write every operation to the unified log under the subsystem
`com.macbridge`. That covers listeners, connections, TLS, pairing, sessions,
USB pipes, RPC calls, controls, automations and stores. Each area has its own
category (`server`, `pairing`, `session`, `usb`, `rpc`, …). Keys, pairing
codes, tokens and payloads are never logged. IP addresses are logged in
full, because they're needed to diagnose network problems; the logs stay on
the device.

- **Xcode:** in the console, filter on `com.macbridge` or on a category.
- **Mac, Console.app:** start streaming, then search `subsystem:com.macbridge`.
  Turn on Action > Include Info / Debug Messages for the detail lines.
- **iPhone:** connect it to the Mac, select it in Console.app, and use the same
  search.
- **Terminal (needs an admin account):**
  `log stream --level debug --predicate 'subsystem == "com.macbridge"'`,
  or `log show --last 10m --info --debug --predicate 'subsystem == "com.macbridge"'`
  for the recent past. Add `AND category == "pairing"` to narrow it down.

Lines starting `nw_` come from Network.framework itself, not from MacBridge.

## What the automated tests already cover

- Every package: `scripts/test-all.sh` (unit tests, protocol fixtures).
- `Packages/IntegrationTests`: agent and companion over real TLS on
  127.0.0.1: pairing, wrong code, rejection, wrong Mac, unknown and
  revoked devices, restart, sleep, identity change, version mismatch,
  heartbeats, pre-authentication rules.
- Real Keychain tests (local only): `MACBRIDGE_KEYCHAIN_TESTS=1 scripts/test-all.sh`.

## Phase 1 checks on real devices

| # | Check | Expected |
|---|---|---|
| 1.1 | Pair the iPhone, quit and reopen the Mac app | The iPhone stays paired and reconnects without pairing again |
| 1.2 | Edit `~/Library/Application Support/MacBridge/devices.json` by hand, restart the Mac app | The Mac app says the device list can't be trusted and offers to pair again; the edited file is in `Quarantine/` |
| 1.3 | Pair the iPhone, force-quit the companion, reopen it | It reconnects to the same Mac without pairing again |
| 1.4 | On the iPhone, Settings > Diagnostics shows the key storage | "Secure Enclave" on any iPhone with one; "Software" means the self-test failed: please report it with the diagnostics export |
| 1.5 | "Forget this Mac" on the iPhone while connected | The device disappears from the Mac's device list |
| 1.6 | Open the companion on the same Wi-Fi as the Mac | The Mac appears in the list within a few seconds, marked "Paired" if it is |
| 1.7 | Deny Local Network on the iPhone (Settings > Privacy > Local Network), reopen the companion | The "Local Network access is off" screen with a button to Settings |
| 1.8 | First launch of the Mac app | Welcome window (M1); "Pair a Device" opens the QR window with a 5-minute countdown; macOS asks about the local network: Allow |
| 1.9 | Scan the QR code with the iPhone | The Mac shows "Allow …?" with a 6-digit code that matches the iPhone's; Allow adds it to Devices with "See activity" on |
| 1.10 | "Codes Don't Match" on the Mac | The iPhone says the Mac didn't allow it; nothing is added |
| 1.11 | Devices > Remove… while the iPhone is connected | The iPhone shows "Removed by the Mac" at once |
| 1.12 | Pause Sharing in the menu | The iPhone shows the Mac as paused; Resume Sharing brings it back |
| 1.13 | Copy Pairing Link, paste it on the iPhone | Pairs the same way as scanning |
| 1.14 | `MacBridge.app/Contents/MacOS/MacBridge --self-check /tmp/mb.json` | The file shows `sharing: on`, `keyStorage: secureEnclave` (Apple silicon), `storeProblem: none` |
| 1.15 | First launch of the iPhone app | "Connect to your Mac" (I1); Scan Code opens the camera (camera prompt) with a Paste button |
| 1.16 | Scan, then compare codes | "Check the code" with the same 6 digits as the Mac and a 2-minute countdown (I3) |
| 1.17 | Scan an expired code, a code from another app, a code rejected on the Mac | The I4 messages: expired / not a MacBridge code / the Mac didn't allow this device |
| 1.18 | Put the Mac to sleep while connected | "Studio Mac is asleep … it reconnects when the Mac wakes"; it reconnects after waking |
| 1.19 | Turn Wi-Fi off and on on the iPhone | "Reconnecting…", then "Connected · Wi-Fi" without restarting the app |
| 1.20 | Settings > Forget This Mac | Back to I1; the Mac's device list no longer shows the iPhone |
| 1.21 | iPad, both orientations | Same screens, readable width, no clipped text |
| 1.22 | Lock the Mac (Ctrl-Cmd-Q) while the iPhone is connected | Reading activity keeps working; actions marked "not while locked" say "Unlock your Mac" (from Phase 3) |
| 1.23 | Mac: Apple menu > Sleep, then wake it | iPhone shows "asleep", then reconnects by itself within a few seconds of waking |
| 1.24 | Switch to another macOS account and back | iPhone shows "being used by another account"; reconnects after switching back. The menu says "Paused while another user is using this Mac" |
| 1.25 | First launch, choose "Not Now" in the welcome window | Menu: "Sharing paused on this network" with Share on This Network; nothing answers on port 47800 (`nc -vz <mac-ip> 47800` from another machine fails) |
| 1.26 | Pair a device (trusts the network), then join another Wi-Fi (e.g. a phone hotspot) | Menu: paused on this network; back on the first Wi-Fi it shares again within a few seconds |
| 1.27 | Settings… > Trusted networks: rename, remove the current one | The label changes in the menu; removing the current one pauses sharing |
| 1.28 | Mesh Wi-Fi, Ethernet, IPv6-only network (S3 pending runs) | The same network keeps one entry; note any "less certain" entries in your report |
| 1.29 | Connected iPhone dashboard | CPU, Memory, Network, Disk and Battery cards (no Battery values on a desktop Mac); values change every 2 s and match Activity Monitor roughly |
| 1.30 | Mac asleep or Wi-Fi off on the iPhone | Cards dim with "Updated N s ago"; values resume after reconnecting |
| 1.31 | VoiceOver on the dashboard | Each gauge, value and chart reads its label and value; charts read "Now …, lowest …, highest …" |
| 1.32 | iPad landscape | Two columns of cards |
| 1.33 | (Later releases) Keep an old iPhone build installed, update only the Mac app | The old iPhone app still connects and shows the dashboard |


## Phase 2 checks

| # | Check | Expected |
|---|---|---|
| 2.1 | Dashboard next to Activity Monitor for a minute (CPU, Memory, Network, Disk) | Within a few percent; memory "used" matches Activity Monitor's Memory Used |
| 2.2 | Download a large file on the Mac | Network "Down" rises within 2–4 s |
| 2.3 | Self-check (1.14) | `footprintMB` under 50 with no device connected |
| 2.4 | Activity Monitor > MacBridge with one iPhone connected for 10 minutes | Average CPU under 2% |


## Phase 3 checks

| # | Check | Expected |
|---|---|---|
| 3.1 | Mac Devices: turn on "Media control" for the iPhone | The iPhone reconnects briefly; the Media card's controls become active |
| 3.2 | Volume slider, Mute, Output picker on the iPhone | The Mac follows; changing volume with the Mac's keys moves the slider within a second or two (also with Bluetooth headphones) |
| 3.3 | Media keys (play/pause, next) the first time | macOS asks to give MacBridge Accessibility; after allowing, the keys work. Before allowing, the buttons are disabled |
| 3.4 | Music card: next track | macOS asks whether MacBridge may control Music (Automation); after allowing, Music skips |
| 3.5 | Mac Settings > Controls: add an app, then open it from the iPhone | The app opens on the Mac; an app not in the list says "isn't in the list" |
| 3.6 | Running apps > Quit on the iPhone | A sheet asks to confirm with Face ID; after confirming the app quits; Finder and MacBridge have no working Quit |
| 3.7 | Allow a Shortcut in Settings, run it from the iPhone | It runs; others aren't listed |
| 3.8 | Lock the Mac, try to open an app from the iPhone | "The Mac is locked"; volume still works |
| 3.9 | Ask for a permission from the iPhone (a disabled control) | The Mac shows "… asks for …" with Allow/Deny |
| 3.10 | Mac menu > Audit Log… | Pairing, grants, removals and commands are listed with time and outcome |


## Phase 4 checks

| # | Check | Expected |
|---|---|---|
| 4.1 | First connection | A "My Mac" dashboard with Activity and Controls pages |
| 4.2 | Edit: add a widget, resize it (small/medium/large), move it, remove it | The layout follows; on the iPad the other device shows the change within a second |
| 4.3 | iPhone and iPad paired with the same Mac, edit on both | Both show the same dashboards; editing an outdated copy shows "changed on another device" and the newer version |
| 4.4 | Turn the Mac off, open the iPhone app | The dashboard is still drawn (dimmed, "Updated … ago") |
| 4.5 | Export a dashboard, import it on another device or Mac | A copy appears; the file has no addresses or keys |
| 4.6 | iPad with a keyboard: ⌘E, ⌘[, ⌘] | Edit mode, previous and next page |
| 4.7 | Largest Dynamic Type, VoiceOver on the edit buttons | Text fits; buttons read "Move earlier", "Change size, now medium", "Remove CPU" |


## Phase 5 checks

| # | Check | Expected |
|---|---|---|
| 5.1 | Mac Settings > Developer: turn on; Devices: allow "See developer status" | Add the Test results, Simulators, Repositories and Builds widgets on the iPhone; they fill in |
| 5.2 | Run tests in Xcode, then look at Test results | The newest run with passed/failed counts |
| 5.3 | Add a repository in a protected folder (Documents/Desktop) | macOS may ask for access; then branch and changes show |
| 5.4 | Allow "Control simulators"; shut down a booted simulator from the iPhone | It shuts down; the badge changes |
| 5.4a | Start a simulator that is shut down from the iPhone | It boots and its window opens on the Mac (Device Hub with Xcode 27, Simulator before) |
| 5.5 | Run a long build | "Builds running" lists it with the elapsed time |


## Phase 6 checks

| # | Check | Expected |
|---|---|---|
| 6.1 | Mac menu › Automations… › New: "Run by hand", step "Show an alert" | A macOS notification; the iPhone's Alerts list shows it (and a local notification if the app is open) |
| 6.2 | Add the Macros widget on the iPhone, press Run | It runs; Recent runs on the iPhone shows "succeeded" |
| 6.3 | "Every day at" a minute from now, step "Mute" | Mutes at that minute; History shows "schedule" |
| 6.4 | "When a value goes above" CPU 80, step alert; load the Mac | One alert when CPU crosses 80 (not every 30 s) |
| 6.5 | "Not between 22:00 and 07:00" on a manual automation at 23:00 | "skipped" with the reason |
| 6.6 | Webhooks on; New automation with "Webhook"; run the curl example shown | 204 and the automation runs; the same request again is refused (replay) |
| 6.7 | Remove the iPhone on the Mac while it owns an automation | The automation shows "Its device was removed" and doesn't run |


## Phase 7 checks (docs 7.8; a cable is needed)

| # | Check | Expected |
|---|---|---|
| 7.1 | Connect the iPhone by cable (trusted, unlocked), app open | The status chip shows "Connected · USB" within a few seconds |
| 7.2 | Turn Wi-Fi off on the iPhone while on USB | Stays connected over USB |
| 7.3 | Pull the cable while connected | Back to Wi-Fi within a few seconds; the dashboard keeps updating |
| 7.4 | Mac on an untrusted network, iPhone on USB | Still connects over USB (USB doesn't depend on network trust) |
| 7.5 | Two iPhones by cable | Both connect over USB |
| 7.6 | Lock the iPhone, sleep the Mac | Reconnects after unlocking / waking |
| 7.7 | Switch macOS user while on USB | The other account's MacBridge doesn't take the device; switching back reconnects |
| 7.8 | Developer ID build (when signing exists) | Same as 7.1: the hardened runtime can reach usbmuxd |
| 7.9 | Unpaired iPhone (Settings › Forget, or a fresh install), cable connected, both apps open | The welcome screen shows "*Mac* is connected by cable" and **Pair over USB** within a few seconds |
| 7.10 | Tap **Pair over USB** | Both screens show the same code; **Allow** on the Mac; the iPhone connects over USB with no QR code |
| 7.11 | Same, but click **Don't Allow** on the Mac | The iPhone says the Mac didn't allow it; nothing is paired |
| 7.12 | Pull the cable before tapping **Pair over USB** | Tapping shows "Lost the cable connection…"; no crash (the card may stay until then) |
| 7.13 | Paired over USB on an untrusted network, then pull the cable | Waits (no Wi-Fi address yet); trusting the network or pairing by code enables Wi-Fi |


## Phase 8 checks

| # | Check | Expected |
|---|---|---|
| 8.1 | `scripts/profile-mac.sh <app>` with an iPhone connected | Traces in build/profiles; CPU and memory within the 1.8 targets |
| 8.2 | Quit MacBridge mid-command (Activity Monitor › Force Quit), reopen | Devices reconnect; `command.outcome` says "unknown" for the lost command |
| 8.3 | Install an older build, use it, then the newer one | Devices, dashboards, automations and settings are kept |
| 8.4 | `scripts/install-ios.sh` | Installs on the connected iPhone; Settings shows the build expiry date |
| 8.5 | iPhone language set to another language / pseudo-language (scheme option) | No clipped or hard-coded English layout breaks |
| 8.6 | `scripts/release-mac.sh` without a Developer ID certificate | A development zip and the message that notarization was skipped |

## Design checks (2026-12-26, compare with the design canvas)

| # | Check | Expected |
|---|---|---|
| D.1 | Home Screen, light, dark and tinted; Mac Dock and Finder | The bridge icon; the water is translucent teal; no white edges |
| D.2 | Cold launch of the iPhone app | The splash: road, piers, water, logo, then the app (about 2 s). With Reduce Motion on, a fade |
| D.3 | Mac menu bar: sharing, paused, failed | The bridge glyph, the paused glyph, the warning triangle; dimmed while starting |
| D.4 | Pair with the cable | iPhone: "Confirm on your Mac". Mac: "Allow this device?", "Connected by cable", no code. Allow → "Paired" for about 1 s |
| D.5 | Pair with a QR code | Both screens show the same code; Paired screen; the comparison code is still required |
| D.6 | Sleep the Mac / switch user / pause sharing / quit the agent | The status chip and message card for each; the values fade; controls are disabled |
| D.7 | Quit an app from Open Apps | Sheet "Quit “App” on <Mac>?", red button "Quit App", then Face ID; the row shows "Quitting…", then "✓ Done" |
| D.8 | Quit a process that refuses | The row says "Failed"; a reason line under the grid; tapping retries |
| D.9 | Edit: toolbar | At rest: Dashboards menu, Edit, More. In Edit: page menu, +, Done |
| D.10 | Edit: resize a CPU card by its handle | Snaps to small / medium / large with a tick; other cards make room |
| D.11 | Edit: hold and drag a card | It moves; the others reflow. VoiceOver: Move Earlier / Later actions |
| D.12 | Edit: tap Disk, choose a volume, set Warn under 50 GB | The card shows that volume; the warning colour appears below 50 GB; other devices see the change |
| D.13 | Add Widget sheet | Searchable list with descriptions; "Added" after adding; it stays open |
| D.14 | Sound Output (medium, then large) | Current output pinned; "All N" opens the full list, which stays open; switching shows "Switching…"; outputs without volume say "Volume is set on …" |
| D.15 | Now Playing while Music plays | Song and artist; "Not Playing" when nothing plays |
| D.16 | Test Results with a failing test | The failing row opens Failed Tests with each message |
| D.17 | Automations › + | "Start from an example" with Quiet evening, Battery is full, Presentation mode; the new one appears and is owned by this device |
| D.18 | Alerts | Unread dots; swipe to read or delete; Read All |
| D.19 | Largest text size (AX5) | One column; label above value; rings become bars; no clipped text |
| D.20 | Build expiry: 7 days left (change the date) | The banner; How opens "Renew This Build" with Copy |
| D.21 | Settings › Appearance: Light, Dark, System Default; each app colour | Changes at once and survives a relaunch; Quit stays red; Black shows as White in dark |
| D.22 | iPad landscape | Sidebar: Mac, status, pages, Automations, Alerts, Settings (no More button, no Done on those tabs); 4 columns |
| D.23 | iPad portrait, and Stage Manager windows narrower than 600 / 1000 pt | Top tabs with a sidebar button; under 600 pt the iPhone layout |
| D.24 | iPad hardware keyboard: hold ⌘ | Dashboard menu: ⌘E, ⇧⌘A, ⌘[ / ⌘], ⌘1–9, ⌃⌘S hides the sidebar |
| D.25 | iPad Edit with a keyboard: arrows, Shift+arrows, Delete, Return | Move, resize, remove, options of the focused card |

Screens can be previewed without a Mac: launch the app with `-demo welcome|awaiting|problem|connected|reconnecting|asleep|unreachable|update|identity|removed`.
