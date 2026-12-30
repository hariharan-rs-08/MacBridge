# 10. Risks and Decision Log

## 10.1 Risk register

Likelihood and impact: H high, M medium, L low.

| # | Risk | L | I | Mitigation | Owner phase |
|---|---|:-:|:-:|---|---|
| R-01 | USB access restricted or changes | M | M | usbmuxd path proven by PhoneBox; Developer ID only; Wi-Fi-first release; checks in 7.8 | 7 |
| R-02 | macOS metric APIs vary by model and OS | H | M | Provider abstraction, availability metadata, public APIs first. Spike S6: all sources checked against Apple's tools on Apple silicon; Intel untested | 2 |
| R-03 | iOS background restrictions | H | M | Foreground sessions; clean `Suspended` state; Mac alerts and optional iCloud alerts (FR-11, ADR-021) | 1 |
| R-04 | Protocol evolution breaks old clients | M | M | Version negotiation, fixtures, long companion support window (4.16) | 1 |
| R-05 | Excessive sampling cost | L | M | Shared samplers, profiles, event-lane conflation. Spike S6: Balanced profile 0.145% of one core; disk capacity on the slow schedule | 2 |
| R-06 | Over-powered remote commands | M | H | Allowlist, per-device grants, no shell, confirmations | 3 |
| R-07 | Local Network permission denied or confusing | H | M | Onboarding screen, clear error, manual host entry | 1 |
| R-08 | Xcode integration instability | M | L | Only `xcresulttool`/`simctl`; optional adapters | 5 |
| R-09 | Agent lifecycle complexity | L | M | One process, `SMAppService.mainApp` (ADR-015) | 1 |
| R-10 | Credential rotation and revocation | M | H | Per-device certs, SPKI pin, rotation with overlap (6.10) | 1 |
| R-11 | **No public API for system-wide Now Playing** | H | M | MVP limited to volume + media keys; per-app Apple Events; MediaRemote out of scope (ADR-017). PhoneBox needs a `/usr/bin/perl` host to reach MediaRemote since macOS 15.4, which shows how fragile that path is | 3 |
| R-12 | Temperature, fan and GPU data only via undocumented SMC/IOAccelerator keys | H | L | Experimental adapters, off by default; thermal state from `ProcessInfo` (ADR-018) | 2 |
| R-13 | Media keys and shortcuts need Accessibility; users may refuse | M | M | Ask only when the feature is enabled; show `osPermissionRequired` | 3 |
| R-14 | Apple Events Automation prompts per target app | M | L | Ask per app on first use; explain in settings | 3 |
| R-15 | Automation used to escalate privileges | M | H | Owner principal, current grants + unattended grants, limits (6.8) | 6 |
| R-16 | Webhook listener exposed on the LAN | M | H | Off by default, localhost by default, HMAC signatures, replay cache (6.9) | 6 |
| R-17 | Conflicts between several companions | M | L | Arrival-order application, state events to all sessions | 3 |
| R-18 | Clock skew distorts freshness | M | L | Agent-clock offset from heartbeats (4.11) | 2 |
| R-19 | 32-bit network counters wrap | H | L | Interface MIB (`IFMIB_IFDATA`) 64-bit counters; spike S6 showed `NET_RT_IFLIST2` truncates to 32 bits on macOS 26; wrap tests | 2 |
| R-20 | iPhone-generated identity can't be used for TLS client auth from the Secure Enclave | M | M | Phase 0 spike S1: mutual TLS with an iPhone-generated identity proven on a device (2026-12-13); Secure Enclave result pending. Fallback: Keychain (non-SE) key, still this-device-only | 0 |
| R-21 | Retired: App Store review of the loopback listener. No App Store distribution | – | – | – | – |
| R-22 | macOS update breaks an adapter | M | M | Adapter isolation, availability reporting, test on betas each summer | 8 |
| R-23 | No App Store on either platform limits reach | M | L | Accepted trade-off (ADR-015) | 0 |
| R-24 | iOS builds expire and must be re-signed and reinstalled | H | H | Build-expiry warning in the app; renewal routine; few builds thanks to ADR-020 | 8 |
| R-25 | iOS install channel limits (device registration caps, employee-only in-house distribution, TestFlight expiry) | M | M | Choose the channel in Phase 0 (10.3) | 0 |
| R-26 | Renderer primitives can't express a needed feature | M | M | Fallbacks, renderer levels, plan primitives per phase; an iOS build when unavoidable. Level 1 frozen with 14 primitives (2026-12-13); unknown operations' responses accepted so new Mac actions need no iPhone update | 1 |
| R-27 | Old companion builds stay in use for a long time | H | M | Support window and compatibility tests (4.16); "Update the iPhone app" hints | 1 |
| R-28 | Router fingerprint unreadable or unstable on some networks | M | L | Fallback fingerprint and one more prompt. Spike S3: works on home Wi-Fi (about 1 ms, matches `arp`); other networks pending | 0 |
| R-29 | Data-protection Keychain not usable by the Developer ID Mac app | L | M | Spike S2: works in a development-signed app, including a Secure Enclave key as the TLS identity (2026-12-13); Developer ID build pending. Hardware-UUID binding as the second check (6.10) | 0 |
| R-30 | Locked-screen detection relies on an undocumented notification | M | L | Tier 3 under ADR-018; assume locked when unknown (4.17). Spike S4 tool ready; device runs pending | 1 |
| R-31 | Hostile repository config makes `git` run code | M | H | Hardened invocation (6.7) and hostile-repository test | 5 |
| R-32 | Several macOS users on one Mac | L | M | Only the active user's agent serves devices (4.17). Spike S4 user-switch run pending | 1 |
| R-33 | CloudKit unavailable for the chosen signing method | M | L | Phase 6a works without it (ADR-021) | 6 |

## 10.2 Decision log

| ID | Decision | Status |
|---|---|---|
| ADR-001 | Native Swift across Apple platforms | Accepted |
| ADR-002 | SwiftUI for companion UI | Accepted |
| ADR-003 | Modular Swift Package architecture | Accepted |
| ADR-004 | Wi-Fi as initial transport | Accepted |
| ADR-005 | USB behind transport abstraction | Accepted; method in ADR-016 |
| ADR-006 | Bonjour for local discovery | Accepted |
| ADR-007 | TLS-protected authenticated sessions | Accepted; refined to mutual TLS 1.3 by ADR-013 |
| ADR-008 | Capability-based authorization | Accepted |
| ADR-009 | No arbitrary remote shell | Accepted |
| ADR-010 | Local-first core product | Accepted |
| ADR-011 | One universal iOS/iPadOS app | Accepted |
| ADR-012 | User-level Mac agent; no privileged daemon | Accepted; refined by ADR-015 |
| [ADR-013](adr/ADR-013-Pairing-and-Device-Identity.md) | QR pairing, Mac approval, per-device mutual TLS identities | Accepted |
| [ADR-014](adr/ADR-014-Wire-Protocol.md) | Length-prefixed JSON frames, typed envelope | Accepted |
| [ADR-015](adr/ADR-015-Mac-App-Structure-and-Distribution.md) | Menu-bar app hosting the agent; Developer ID; no App Store on either platform; macOS 15 / iOS 18 | Accepted |
| [ADR-016](adr/ADR-016-USB-Transport-via-usbmuxd.md) | USB through usbmuxd, inverted direction, TLS end to end | Accepted, Developer ID only |
| [ADR-017](adr/ADR-017-Media-Control.md) | Volume + media keys + per-app Apple Events; no MediaRemote | Accepted |
| [ADR-018](adr/ADR-018-Undocumented-Interfaces.md) | API tiers; undocumented interfaces optional and isolated | Accepted |
| [ADR-019](adr/ADR-019-Trusted-Networks.md) | Listen only on trusted networks, recognised by a router fingerprint | Accepted (spike in Phase 0) |
| [ADR-020](adr/ADR-020-Agent-Driven-Companion.md) | Thin companion: native renderer for agent-defined widgets and dashboards | Accepted |
| [ADR-021](adr/ADR-021-Optional-iCloud-Alerts.md) | Optional alerts through the user's iCloud | Proposed |

### Decided by default (2026-12-13, revisit after the end-of-project test)

The product owner asked for the build to continue through every phase
without review stops and to test at the end. These defaults close the
items that were waiting for a decision; each can be changed after testing.

| Item | Default |
|---|---|
| UX Q1: when sharing starts | After onboarding, on trusted networks only. (The extra rule "only while a device is paired or a pairing window is open" was dropped while building: the pairing-window rule already limits claims, and the extra state made sharing harder to explain.) |
| UX Q2: devices without a camera | Yes: "Copy pairing link" on the Mac, "Paste link" on the companion |
| UX Q3: permission names | As drafted |
| UX Q4: Mac asleep | "The Mac is asleep. MacBridge can't wake it; it reconnects when the Mac wakes." |
| UX Q5: identity warning | As drafted; actions "Pair again" and "Remove this Mac" |
| Renderer level 1 | The 14 proposed primitives (S5 result), with the `list` and `picker` bindings designed in 4.14 |
| Companion key storage | Secure Enclave when TLS client authentication accepts it (checked once at first launch), otherwise a software key, this device only |
| Mac signing | Apple Development for local builds; a scripted Developer ID sign, notarize and staple step runs when a Developer ID certificate is present |
| iOS install channel | Development builds installed from Xcode or `devicectl`; the app warns 14 days before the profile expires |
| Mac updates | No in-app updater (Sparkle dropped 2026-12-15): a new version is a notarized zip on GitHub Releases that the user installs over the old app; settings and pairings stay, as they live outside the app bundle |
| VPN, internet access, iCloud alerts (6b), installing the companion over USB | Not in scope |
| S1/S3/S4 device runs, S5 accessibility | Built on the written fallbacks; the device checks are in the [test guide](13-Test-Guide.md) |
| Apps devices may open, at first | Safari, Music, Notes, Mail and Calendar when installed; the Mac user edits the list in Settings |
| Grant changes on a connected device | Its sessions restart (`goodbye(restarting)`) so the new capability list applies at once |
| User buttons and macros (FR-07) | Built with automations in Phase 6: manual automations appear as buttons on every paired device; each step is authorized with the running device's grants |
| Automation editor | On the Mac only for now; devices can list, run, enable/disable their own and see history (the API already accepts device-owned automations) |
| Webhook LAN binding with TLS (6.9) | Not built: the listener binds to 127.0.0.1 only |
| Notifications 6b (iCloud) | Not in scope (decided earlier) |
| Switching between Wi-Fi and USB (7.6) | A transport-switch reconnect (no backoff) instead of make-before-break; subscriptions come back by themselves |
| Pairing over USB (docs 7.4) | An unpaired iPhone on the cable can pair without a QR code. The Mac sends the link through the pipe; TLS pin, comparison code and approval on the Mac are as with a QR code. It reuses an open pairing window's code. It doesn't trust the network (ADR-019). Offered only while the iPhone has no paired Mac. | Built |
| Design canvas (2026-12-26) | The app follows the Claude Design canvas "MacBridge identity and app", condensed in [docs/ux/design-spec.md](ux/design-spec.md): icon, splash, theme tokens, six app colours, restyled screens |
| Toolbar (2026-12-26) | At rest: Edit leading; Dashboards menu and More trailing (changed later the same day at the user's request); the connection status becomes the navigation subtitle while scrolled. In Edit: Page menu, Add Widget, Done. This replaces the "always visible" layout of 3bacfa7, as the design shows |
| USB pairing confirmation (2026-12-26) | No comparison code over the cable; the Mac asks "Allow this device?". Risk recorded in ADR-016 |
| Renderer level 2 (2026-12-26) | Widget sizes, per-size layouts, options with `$config` substitution, "All N" lists (ADR-020) |
| "Couldn't reach" while pairing | After 30 s per address, not the design's 10 s: the first pairing must survive the Local Network prompt (f3ab3d2) |
| Now Playing source | The Mac's system Now Playing through Apple's perl and a bundled library (private MediaRemote), so browser video shows; Music and Spotify through AppleScript if it stops working (ADR-017, 2026-12-26) |
| Battery wording | One line under the state ("48 min until full", "3 h 10 min left", "On power adapter") instead of "Until full" and "Time left" rows showing "–" (2026-12-26) |
| Open Apps | One button per app: Open while it isn't running, Quit while it is (2026-12-26) |
| Renderer level 3 (2026-12-26) | Now Playing follows the design (artwork, glass buttons, nothing-playing states) through one new primitive, `artwork`, and optional fields (ADR-020), not a native one-off view. Level-2 companions draw the old card as fallback |
| State on appear (2026-12-26) | A card coming on screen, or the app becoming active, asks the Mac once for the state its widget shows (`state.snapshot`, a one-off read added for this; a `state.subscribe` request opened a stream each time and used up the session's 16 subscriptions), so Now Playing is current at once instead of after the Mac's next 10 s update. At most once per 2 s per set of topics |
| Accurate metrics (2026-12-26) | Rates (CPU, network, disk I/O) come from two reads 0.2–75 s apart: closer reads reuse the last answer, an older baseline starts again, so a card never shows an hour's average. Network and disk I/O are summed per interface and per drive present in both reads, so plugging or ejecting one never shows a huge spike; a counter that went down counts from zero. Disk images are left out of disk I/O (already counted on their drive). Volumes reporting 0 "available for important use" fall back to what is free now. When nobody was watching, the first values are read fresh, with a 0.3 s second read for rates. Metrics of an interface or volume that went away are dropped. Disk sizes use Finder's units (`storage`, level 5); memory keeps 1024³ units like Activity Monitor |
| Claude widget (2026-12-26) | For Pro, Max and Ultra plans, from Claude Code's status line (the only documented source of the plan's usage limits; the Admin API needs a Console organisation). **Connect** in Mac Settings › Claude installs `…/MacBridge/ClaudeCode/statusline.sh` and sets it as `statusLine` in `~/.claude/settings.json` (a backup copy is kept; the file is rewritten with sorted keys). A status line the user had keeps running behind ours with the same input; **Disconnect** restores it and deletes the data. The script keeps the newest input per session; the agent reads them (`claude` topic, "See activity" permission), deletes files after 8 days, and uses the newest session that reported limits. A window past its reset time shows 0% until the next reply. Bands: orange from 75%, red from 90%. Today's cost is Claude Code's own estimate at API prices, summed over sessions updated today. Limits refresh only when Claude Code replies |
| Play/Pause response (2026-12-26) | The button swapped only at the Mac's next Now Playing read (5–10 s): the read right after the key usually ran before the player switched and found no change, and a read already running when the key was pressed counted as fresh. Now the iPhone swaps Play and Pause at once (`ActionRef.expect`, undone after 4 s if the Mac doesn't agree or the key fails), and the Mac reads again 0.3, 1, 2.5 and 4.5 s after a media key, sending the state as soon as it changes; a read that started before the key no longer counts as fresh |
| App icons (2026-12-26) | Open Apps and Running Apps show each app's icon, sent by the Mac on request (`apps.icon`, 96 px PNG) like album covers: any app can appear, so icons can't be built into the iPhone. Only listed apps' icons, only to devices that may see the lists; its own rate limit. Icons are kept for the session, not on disk |
| Remove Widget menu (2026-12-26) | Long press on any card outside editing: Remove Widget (destructive: red text and `trash` icon). No confirmation, like the edit-mode badge; Add Widget puts it back |
| Antigravity problem states (2026-12-26) | Centred in the card, text centred and up to 3 lines (`centred`), so "On your Mac, open MacBridge Settings › Antigravity…" isn't cut to one line. Claude's "Waiting" and "Not connected" keep the leading layout |
| AI cards (2026-12-26) | Claude and Antigravity follow the Figma AI cards: one layout for small and medium (percent used in large type, limit icon at the trailing edge, coloured bar, reset time), no large size (Claude's today's cost and sessions are still in the `claude` topic, not shown). Antigravity shows percent used, like Claude (not what's left, as Antigravity does), for the model group closest to a limit, named in the title row. "Reset 7:00 PM" in the design is written "Resets", like the weekly line. Logos and the 5-hour glyph are built into the iPhone app (renderer level 6), not sent by the Mac: crisp and instant; a new AI widget's logo needs an iPhone update. The Antigravity logo uses blur filters the asset catalog's vector support can't draw, so it ships as PNGs rendered once with headless Chrome; Claude's logo and the glyph are vectors |
| Now Playing button placement (2026-12-26) | Play controls and Open Music hug the trailing edge in every state (`spread`), at least 12 pt from the text; before, Open Music sat right after the short "Not playing" text |
| Antigravity widget (2026-12-26) | From Google's `agy usage --json` (the documented, scriptable quota command). MacBridge doesn't ship agy (Google's binary, self-updating, signs in through the Keychain): Settings › Antigravity finds it (`~/.local/bin`, Homebrew), or opens Terminal with Google's installer (no flags: the macOS script takes only `--dir`; `--skip-path` is Windows-only and made it stop, so its `agy install` step may add `~/.local/bin` to the shell's PATH) and then `agy login`, through `.command` files, so the person sees what runs and no Automation permission is needed. agy runs with no shell, fixed arguments, a 25 s timeout and its own working folder, at most every 5 minutes (1 minute after a problem), only while a device shows the card, never blocking a device (answer from the last read, a new read in the background); a passing failure keeps the last quota. Not signed in is told apart with `agy login --status`. The JSON is read tolerantly (CLI envelope or bare groups; `id`/`bucketId`; fraction or amount; disabled buckets and lines around the JSON skipped); the field names come from agy 1.5.22's output as recorded by ClaudeBar, since Google documents the command but not its fields. Shows what's left, as Antigravity does: orange under 25%, red under 10%. Cursor: skipped for now (usage only through a team admin's Admin API key) |
| Running Servers (2026-12-29) | Listening TCP sockets of the user's own processes, read with libproc (`proc_pidfdinfo`, no `lsof`), every 5 s only while a device asks. "Dev servers" are command-line programs: anything inside an `.app` (except Postgres.app's `Contents/Versions`), `/System`, `/usr/libexec`, `/usr/sbin` and agent CLIs (claude, cursor-agent, agy, codex) are left out; the option "Show all listening ports" shows them. MacBridge itself is never listed |
| Stopping servers (2026-12-29) | SIGTERM (never SIGKILL), after Face ID on the device (`processes.signal`, not while the Mac is locked). Rows are named "pid:start time" and the Mac scans again before signalling, so a reused PID is never stopped. Started from a shell, the command typed there (`npm run dev`, the child of the highest shell in the parent chain) is stopped with its process group, never the shell or MacBridge's group; otherwise the process alone |
| Restart (2026-12-29) | Only for servers started from a shell: after the stop (waits up to 5 s), the typed command runs again in a new Terminal window from a `.command` file (every word shell-quoted, `cd` to its folder first; files older than an hour are deleted), so its output and Ctrl-C stay with the person. Servers launchd started (brew services) get Stop only. Same Terminal helper as Antigravity's install and sign-in (`TerminalScript`) |
| Bluetooth widget (2026-12-29) | Paired devices from IOBluetooth with connect and disconnect notifications. Turning Bluetooth on or off has no public API, so the card only says it's off. Reading needs "See activity"; Connect and Disconnect "Media control". Disconnecting a keyboard, mouse or trackpad is its own operation (`bluetooth.disconnectInput`) that asks first, because the Mac may be left without input; the Mac refuses the other operation for them. Battery: IORegistry `BatteryPercent` (Magic accessories) and `system_profiler SPBluetoothDataType -json` (AirPods, headphones; ~1 s, in the background at most every 60 s, only while an audio device is connected and a device is watching). Needs macOS's Bluetooth permission (`NSBluetoothAlwaysUsageDescription`); denied shows how to allow it. IOBluetooth may call its connection callbacks on its own thread, so they are `nonisolated` and continue on the main thread (a main-actor callback there stopped the app on Connect) |
| Glass buttons (2026-12-26) | Every widget button is Liquid Glass on iOS 26: text buttons are glass capsules (red text for Quit, Stop and other stopping actions), icon buttons glass circles (34 pt in list rows, 44 pt elsewhere), Mute a glass circle tinted with the app colour when on, Sound Output's Change a glass capsule. Before iOS 26 they keep the bordered look. Open Apps shows one button per app: Open while closed, Quit while running |
| Now Playing never blocks (2026-12-26) | The media state answers from the last song read and never waits for the Now Playing helper; a stale reading (over 5 s) starts one background read, and the state is sent again when the song changes. A read stuck over 15 s is given up. AppleScript reads of Music and Spotify have a 2 s limit (the default is 2 minutes on the main thread). Fixes "State provider for topic media didn't answer within 3 s" |
| Battery redesign (2026-12-26) | Figma WBattery, renderer level 4 (level-3 card as fallback). Colours come from the battery level only, never the app colour: red at 20% or less, orange to 60%, green above; the band is decided on the Mac (`power.band`). Low Power Mode is shown, not switched (switching needs an administrator password). Chip says "Plugged in" / "Unplugged" (not the design's "Plug in" / "Plug out"). Time left on battery is kept ("On battery · 3 h 10 mins left"). Thermal state is no longer on the card (the metric stays for automations) |
| Sliders and limits (2026-12-26) | While dragging, a slider sends at most 5 values a second plus the last one, so the Mac follows the finger. `OperationPolicy.continuous` ops (`audio.setVolume`, `audio.setDeviceVolume`) count against their own limit (100 per 10 s per device), not the 20-per-10-s command limit, so a drag can't lock out other buttons. The album cover is read in the background so the media state answers within the 3 s budget; the simulator list is reused for 10 s |
| Title-row chips (2026-12-26) | `BadgeNode.inTitleRow` draws a status chip at the trailing end of the card's title (shrinks to its symbol on a narrow card); `BadgeNode.levels` colours text values that aren't level words. Additive to renderer level 3: older companions draw the chip in place. Battery samples at once on an IOKit power-source change instead of waiting up to 30 s |
| Started simulators are shown (2026-12-28) | `simctl boot` starts a simulator without a window, so the Mac then opens it: Device Hub with Xcode 27, the Simulator app before (ADR-018) |
| Shared design package (2026-12-28) | `BridgeDesign` holds the tokens, app colours and glass buttons for both apps (docs 3.4, kind `ui`). The Mac app takes its status colours, spacing and corners from it and keeps macOS controls and text colours |
| Package strings (2026-12-28) | Each package with user-facing text has its own string catalog and looks strings up with `bundle: .module`; a test checks that every string is in it |
| Button meaning (2026-12-28) | `role`, `progressLabel` and `failureText` in the definition (renderer level 7, ADR-020), instead of tables of operations and English labels on the iPhone. Confirmation wording stays native |
| Renderer level 8 (2026-12-29) | Row details sheet, growing list cards on iPhone, two columns on iPad large, tones and symbols inside a row's text, the row's VoiceOver sentence and grouped "All N" sheets (ADR-020, design V15). Running Servers and Bluetooth need it and send their level 3 layout as the fallback. Default chosen: the small Running Servers card has no Show All button (no card-wide tap in the renderer yet); people resize it to see rows |
| Server rows keep their id (2026-12-29) | A server started from a terminal is named by a hash of its folder and command, so Restart keeps its row, its place and an open details sheet; Stop and Restart name the process by `ref` ("pid:start") as before. While it restarts, the row says "Opening Terminal on the Mac" and "Restarting…" for up to 15 s. CPU % is the CPU time between two 5 s scans; memory is the resident size. No command line in the details (user's choice) |
| Only servers stop (2026-12-29) | With "Show all listening ports" on, apps and macOS processes are listed but have no Stop, and the Mac refuses `servers.stop` for anything that isn't a dev server |
| Status in the navigation bar (2026-12-29) | The connection status sits in the middle of the navigation bar at rest (`.principal`), as an icon and text with no capsule (StatusChip). In the iPad sidebar it stays under the Mac's name; at the largest text sizes it is on the page, with the navigation subtitle once it scrolls away. "Waiting to connect…" shows while iOS hasn't allowed the local network. Edit stays on the leading side (user's earlier choice) |
| Mac Lock (2026-12-29) | Lock uses the login framework's immediate lock and falls back to display sleep; Wake declares user activity; Keep Awake holds a no-idle-sleep assertion for 1 h, 3 h or until turned off (the card's option). No Unlock: macOS unlocks only with the password, Touch ID or an Apple Watch. New permission "Lock and wake the Mac" (`system.power`), allowed while the Mac is locked by default so Wake works |
| AI usage cards (2026-12-30) | Claude and Antigravity follow the 2026-12-30 design at renderer level 9: limits side by side on medium, Antigravity large with both groups of models, the bar in the app colour, orange from 80% and red at 100% (was 75% and 90%), VoiceOver says "Almost out" or "Used up", the 5-hour reset counts down ("Resets in 2 h 10 min", sent again with the state hub's 10 s refresh; clock time when used up and for weekly), "Starts when you use it" at 0%. The limit icons stay the app's own (user's choice). Claude gets "Claude Code isn’t installed" (its command in a usual place or `~/.claude`); no sign-in check, which would mean reading Claude Code's login files. Defaults chosen: the Claude not-installed text says to install Claude Code, because MacBridge Settings has no installer for it; Antigravity's large card shows at most two groups (agy reports two today) |
| Subscriptions follow the dashboard (2026-12-28) | The iPhone subscribes to the metric groups and state topics of the selected dashboard's widgets; before the dashboards are known, to the whole catalog. A chart starts empty when its widget is added or its dashboard chosen |
| State updates (2026-12-28) | A provider's change reads only its topics, once for all devices, and a device gets a snapshot only when its values changed. A provider over 3 s keeps its last values and its answer is sent when it comes |
| Sample times (2026-12-28) | `metrics` snapshots carry `sampledAt` per group (additive). Charts keep readings by time and show the window they name. With an older Mac app a chart can still show repeated points |
| Large cards (2026-12-26) | Only CPU, Network, Simulators and Running Apps come large (Running Apps: 4 rows medium, 9 large; Simulators: 3 and 8, then "All N"). CPU has no small. Memory is medium only; Disk, Battery and Sound Output small and medium. Placed cards in a size that's gone show the nearest offered one |
| Album cover (2026-12-26) | Shown. The iPhone fetches it by id with `media.artwork` once per song; the state sent every few seconds carries only the id (ADR-017) |
| Pages per dashboard (2026-12-26) | Four from the iPhone, so every page fits in the tab bar (design S23Four); the Mac still accepts up to 10 so older dashboards save. Page names typed in the sheet: up to 20 characters. Each page may save an SF Symbol as its icon, chosen from 70 in the app |
| Locking the phone | The session stays up for 25 s after the app leaves the screen (background task), then closes as before. A quick lock and unlock no longer reconnects (2026-12-26) |
| USB retry after the app closes | The Mac dials the cable again every 1–2 s, not up to 8 s: a refused dial only reaches usbmuxd, so unlocking reconnects over USB in about a second (2026-12-26) |
| iPad sidebar | Pages are plain tabs, not a TabSection (the top bar showed a section as one tab); selected rows use the system style, not the design's light fill. Hiding the sidebar (⌃⌘S) uses UITabBarController, as SwiftUI has no API for it |
| Lock when I leave (automation template) | Not built: the Mac has no "device left" trigger and no Lock Screen operation |
| Alerts read and delete | Kept on each device: the Mac's alert model has neither, so deleting only hides the alert on that device |
| USB with several paired Macs on the companion | The companion pairs with one Mac at a time today, so the pipe hello names that pairing's device ID |

## 10.3 Open decisions

- Signing team for Developer ID and device builds (blocks the Developer ID part of the key-storage spike, R-29).
- Whether a user-managed VPN (Tailscale) becomes a supported, documented setup.
- iOS signing and install channel (Ad Hoc, in-house, internal TestFlight, or Xcode builds), and who renews builds (R-24, R-25).
- Whether the Mac app should also install companion builds over USB.
- Whether iCloud alerts (ADR-021) ship.
- Exact set of metrics per Mac model and OS version (output of Phase 0 spike).
- Whether optional remote access over the internet is ever in scope.

Resolved since revision 1: pairing design (ADR-013), wire framing and
serialization (ADR-014), agent placement (ADR-015), USB method (ADR-016),
media control (ADR-017), trusted networks (ADR-019), agent-driven
companion (ADR-020), App Store distribution (not used), minimum OS versions
(ADR-015: macOS 15, iOS 18).

## 10.4 ADR template

Each ADR in [`adr/`](adr/) records:

- Context and problem.
- Constraints.
- Options considered.
- Decision.
- Consequences and trade-offs.
- Security and privacy implications.
- Date and status.

Do not silently change an accepted decision. Update the ADR and the
related architecture documents when a decision changes.
