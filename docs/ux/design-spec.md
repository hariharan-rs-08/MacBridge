# Design spec: MacBridge identity and app

A condensed reference of the design canvas **"MacBridge identity and app"**
(<https://claude.ai/artifact/RbhSGhcRZY1LdSUsXHwCc8>, private to its owner), so
implementers can work without opening the canvas. Values here are copied from
the canvas boards, their notes and the interactive prototype script.

Conventions used below:

- "Studio Mac" is the design's sample Mac name. In code, always use the real Mac name.
- Sample data (Harbor, Xcode, AirPods Pro, song titles) is illustrative only.
- In the shipped strings, apostrophes and quotes are typographic (’ “ ”), as in the design: "Couldn’t", "Quit “Xcode”". This document writes plain apostrophes for readability.
- "Changed" and "Added" mark where the design departs from the original written brief.

---

## 1. Canvas pages

| Page | What it holds |
|---|---|
| Prototype: tap through the app | Interactive iPhone and iPad prototypes, light and dark. Includes a side panel to simulate outside events (Mac asleep, cable plugged in, pairing failures). |
| 1 Final logo | The "Two Spans" icon, its six appearances, construction, Mac icon, menu-bar glyph, wordmark, accent colour. |
| 2 Splash screen | Splash on iPhone and iPad, light and dark, plus a step-by-step storyboard. |
| 3 Design system | Colour, type/spacing/corners, widget anatomy, all widgets, status chip and Mac messages, buttons, Sound Output states, app colours. |
| 4 iPhone: pairing | Welcome through Paired, plus seven pairing problems. |
| 5 iPhone: dashboard and editing | The three dashboard pages, stale values, Sound Output, Edit mode (resize, move, options, menus), notices, largest text. |
| 6 iPhone: Mac states and settings | Mac states, identity changed, removed, actions, automations, alerts, settings, app colour, build expiry. |
| 7 iPad | Sidebar and top tabs, Sound Output, Settings, edit mode, resizing, menu-bar shortcuts, window sizes. |
| 8 Components | Reusable parts: icon, glyph, wordmark, splash, every widget, status chip, nav bar, tab bar, Mac message, resize handle, appearance settings, and the two prototype apps. |
| 9 Earlier concepts | "Shared Window" and "Clasp" logos. Not chosen; ignore. |

---

## 2. Logo: "Two Spans"

### Meaning

One bridge, with a **wide opening for the Mac** and a **narrow one for the
iPhone**. The water is a pane of glass, so the piers show through it.

### Layers (Icon Composer)

Supplied artwork is a flat square, 1024 × 1024, with no rounded corners,
shadows or shine. The system draws the rounded shape and the glass finish.

| Layer | Position | Content | Finish |
|---|---|---|---|
| Sky | Background (set in Icon Composer) | Vertical gradient `#1C8FA3` (top) to `#083B47` (bottom) | n/a |
| Bridge | Middle | White `#FFFFFF`, even-odd path below | Glass, solid, neutral shadow at 50% |
| Water | Front | `#7FD6DC` rectangle | Glass, 45% translucent, soft shadow |

In `Theme.swift` these are `Theme.skyTop`, `Theme.skyBottom` and `Theme.water`.

### Geometry (1024 grid, y grows downwards)

| Part | Numbers |
|---|---|
| Deck | Full width, y 300 to 412 (112 tall) |
| Body | x 120 to 904, from y 412 down to y 820 |
| Piers | 104 wide each: x 120–224, 554–658, 800–904 |
| Wide opening (Mac) | x 224–554, 330 wide, semicircle radius 165 centred at (389, 623); straight sides from y 623 to 820 |
| Narrow opening (iPhone) | x 658–800, 142 wide, radius 71 centred at (729, 529); straight sides from y 529 to 820 |
| Water | x 0–1024, y 700 to 1024 (covers the lower piers) |
| Safe area | 100 in from each edge (an 824 × 824 square) |
| Grid | 128-unit squares (8 × 8) |

Bridge path, for reference:
`M0 300H1024V412H904V820H120V412H0Z M224 820V623A165 165 0 0 1 554 623V820Z M658 820V529A71 71 0 0 1 800 529V820Z` (even-odd fill).

### Appearances (iPhone and iPad)

All six system appearances are supplied: **Default, Dark, Clear light, Clear
dark, Tinted light, Tinted dark**. The canvas images are previews of the glass;
the artwork stays flat. Checked at actual sizes 83, 76, 60, 40, 29 and 20 pt
(dark at 60, 40, 29, 20 pt).

### Mac app icon

- The same layered file as iPhone and iPad. The system adds the rounded square, the margin and the glass.
- Previewed at 256, 128, 64, 32, 16 pt, with a margin of 9.77% (100/1024) and a drop shadow (0, 2, blur 5, 28% black).
- MacBridge has no Dock icon, so people meet it in Finder, the installer and Login Items. A dark appearance is supplied.

### Menu-bar glyph (macOS template image)

A monochrome template drawn on an **18-point grid**, so its edges land on half
points. macOS colours it. Checked at 16, 18 and 22 pt, light and dark menu bars.

| State | Drawing (18 × 18 viewBox) |
|---|---|
| Sharing | Solid bridge: deck bar x 1.75–16.25, y 3.5–6 (round ends r 1.25); body x 2–16, y 6–14.5 (bottom corners r 0.5); wide arch cut-out x 4–9.5 up to y 10.25 (r 2.75); narrow arch x 11.5–14 up to y 8.75 (r 1.25). |
| Sharing paused | The piers become a pause symbol: the same deck bar, plus two bars x 4.5–7.5 and x 10.5–13.5, y 7.5–14.5, corners r 0.75. |

The iPhone "Sharing paused" state uses `pause.circle`, the same idea as the paused glyph.

### Wordmark

- The menu-bar glyph followed by "MacBridge" in a bold sans, drawn as outlines.
- Two colourways: **Deep water `#0A4A58` on white**, and **Limestone `#F2FBFB` on deep water `#0A4A58`**.
- Clear space: keep the height of the mark free on every side. Minimum size: 110 pt wide.
- With the app icon: the icon on the left, then the word "MacBridge" alone (no glyph) in ink `#10242A`.

### Accent colour: "Shallows"

One accent, two values. It stays clear of the green, orange and red used for
thresholds, so a tint is never read as a status.

| | Light `#0B6E80` | Dark `#7FD6DC` |
|---|---|---|
| On white / on black | 5.9:1 on white | 12.5:1 on black |
| On grouped background / on card `#1C1C1E` | 5.2:1 | 10.1:1 |
| Text on a filled button | White, 5.9:1 | Dark `#06191F`, 10.7:1 |
| Wrong mode (not used) | 3.5:1 on black | 1.6:1 on white |

---

## 3. Splash screen

The launch screen is a plain colour; the splash then builds the logo and flies
through the Mac's (wide) arch into the app. All motion uses
`cubic-bezier(.22, 1, .36, 1)` (a strong ease-out). With Reduce Motion on, show
the finished state with no animation.

| Time | What happens | Prototype keyframes |
|---|---|---|
| 0.0 s | Plain colour, the same as the static launch screen | Sky gradient fades in, 0–0.3 s |
| 0.2 s | The road crosses from left to right | Deck `scaleX` 0 → 1, 0.1–0.52 s |
| 0.5 s | The piers drop from the road | Piers and body slide down from −420, 0.38–0.78 s |
| 0.7 s | Water rises around them | Water slides up from +1000, 0.6–1.02 s |
| 1.25 s | The logo is complete, with the name | Name fades in and rises 24 pt, 0.9–1.2 s; held until 1.45 s |
| 1.7 s | The view moves through the Mac's arch | Zoom 1 → 14× about the wide arch centre (389, 600 on the 1024 grid), 1.45–2.0 s, accelerating then easing |
| 2.0 s | The app is there, ready to use | App scales 0.95 → 1, 1.45–2.0 s; splash gone |

Splash colours:

| Role | Light | Dark |
|---|---|---|
| Launch screen colour | `#137587` | `#0F2830` |
| Sky | `#1C8FA3` → `#083B47` | `#173C47` → `#050F13` |
| Bridge | `#FFFFFF` → `#DDF3F5` | `#DDF4F6` → `#9AD3DA` |
| Water | `#6CCBD6` → `#0F5F6E` | `#3F9FAE` → `#0E3E49` |
| Name (ink) | `#10242A` | `#F2FBFB` |

Logo scale: `min(screen width, 560) / 1024`. Top inset 150 pt on iPhone, 120 pt on iPad.

---

## 4. Colour tokens

From the prototype's theme object (`TH`) and the Colour board (D1). The Swift
column is the name in `Packages/BridgeDesign/.../Theme.swift`.

| Token | Swift | Use | Light | Dark |
|---|---|---|---|---|
| bg | `background` | Behind cards | `#F2F2F7` | `#000000` |
| card | `card` | Widgets and list groups | `#FFFFFF` | `#1C1C1E` |
| sheet | `sheet` | Sheet background | `#F7F7FA` | `#1C1C1E` |
| scard | `sheetCard` | Cards inside a sheet | `#FFFFFF` | `#2C2C2E` |
| ink | `label` | Titles and values | `#0B1215` | `#FFFFFF` |
| sec | `secondaryLabel` | Captions, units, old values | `#5C6469` | `#A9B0B4` |
| ter | `tertiaryFill` | Chips, search fields, idle icon tiles | `rgba(120,120,128,0.16)` | `rgba(120,120,128,0.34)` |
| sep | `separator` | List separators | `rgba(60,60,67,0.2)` | `rgba(235,235,245,0.2)` |
| acc | app colour text tone | Links, icons, tinted buttons | `#0B6E80` | `#7FD6DC` |
| accf | app colour fill | Filled buttons, toggles, selected tab | `#0B6E80` | `#7FD6DC` |
| onacc | app colour on-fill | Label on a filled button | `#FFFFFF` | `#06191F` |
| tint | (derived) | Tinted button background (acc at 12% · 18%) | `rgba(11,110,128,0.12)` | `rgba(127,214,220,0.18)` |
| soft | (derived) | Second chart series, current-output tile in dark | `#7DB4BE` | `#3D7F88` |
| ok | `normal` | Normal threshold text and icons | `#1D7236` | `#5EDC7F` |
| okf | `normalFill` | Normal fill (bars, dots) | `#34C759` | `#30D158` |
| warn | `warning` | Warning text and icons | `#8A4500` | `#FFB54A` |
| warnf | `warningFill` | Warning fill | `#FF9500` | `#FF9F0A` |
| crit | `critical` | Critical text, failed, every destructive action | `#C4161C` | `#FF7B73` |
| critf | `criticalFill` | Solid red button | `#D70015` | `#D70015` |
| critt | (derived) | Tinted destructive button background | `rgba(215,0,21,0.09)` | `rgba(255,105,97,0.2)` |
| glass | (system glass) | Floating toolbar and tab bar stand-in | `rgba(255,255,255,0.78)` | `rgba(44,47,50,0.82)` |
| scrim | (system) | Behind sheets and dialogs | `rgba(0,0,0,0.28)` | `rgba(0,0,0,0.55)` |

On real devices, use system Liquid Glass (iOS 26+) for `glass` and the system
sheet dimming for `scrim`; the values only describe the prototype.

Contrast on a card (D1):

| Token | Light | Dark |
|---|---|---|
| Accent | 5.9:1 | 10.1:1 |
| Label | 18.8:1 | 17.0:1 |
| Secondary label | 6.0:1 | 7.7:1 |
| Normal | 5.9:1 | 9.7:1 |
| Warning | 7.1:1 | 9.6:1 |
| Critical | 6.0:1 | 6.7:1 |

Rules:

- **Stale values:** old values drop to **42% opacity** (`Theme.staleOpacity`), always with "Updated 25 s ago" in words. Titles stay at full strength. VoiceOver adds "old value". Controls are disabled.
- **Thresholds:** colour is never the only signal. Always pair it with a tick or a triangle **and** a word (Normal, Warning, Critical, Low, Failed).

---

## 5. App colours (D8Tints)

People pick an app colour in Settings. It changes buttons, charts, controls and
the selected tab. Each colour has an exact **fill** and a deeper (light mode) or
lighter (dark mode) **text tone** for links, icons and tinted buttons, so text
stays readable on cards. **Danger red, warning orange and normal green never
change with the app colour.** Quit stays red with every app colour.

Light mode:

| Name | Fill | Text tone | On-fill label | Text on card | Button label |
|---|---|---|---|---|---|
| MacBridge (default) | `#0B6E80` | `#0B6E80` | `#FFFFFF` | 5.9:1 | 5.9:1 |
| Black | `#000000` | `#000000` | `#FFFFFF` | 21.0:1 | 21.0:1 |
| Blue | `#007AFF` | `#0064D2` | `#FFFFFF` | 5.5:1 | 4.0:1 |
| Orange | `#FF9500` | `#9A4D00` | `#2B1600` | 6.1:1 | 7.8:1 |
| Purple | `#9B45CF` | `#8A35B8` | `#FFFFFF` | 6.3:1 | 5.0:1 |
| Pink | `#D6338A` | `#B8226F` | `#FFFFFF` | 6.0:1 | 4.4:1 |

Dark mode:

| Name | Fill | Text tone | On-fill label | Text on card | Button label |
|---|---|---|---|---|---|
| MacBridge (default) | `#7FD6DC` | `#7FD6DC` | `#06191F` | 10.1:1 | 10.7:1 |
| White (Black in light) | `#FFFFFF` | `#FFFFFF` | `#000000` | 17.0:1 | 21.0:1 |
| Blue | `#0A84FF` | `#6BB6FF` | `#FFFFFF` | 7.9:1 | 3.6:1 |
| Orange | `#FF9F0A` | `#FFB03B` | `#2B1600` | 9.3:1 | 8.3:1 |
| Purple | `#BF5AF2` | `#DCA6FB` | `#000000` | 8.8:1 | 5.9:1 |
| Pink | `#FF6FB5` | `#FF9CCB` | `#2A0016` | 8.8:1 | 7.3:1 |

Notes:

- **Black becomes White in dark mode**, because black controls would vanish on a black screen. Its name in Settings changes with it ("White"). Toggle knobs on White use `#1C1C1E`.
- **Orange** (Apple orange `#FF9500`): white text on it is only 2.2:1, so its filled buttons use dark text (7.8:1). It is close to the warning colour; warnings always add a triangle and a word.
- Purple and pink are the design's additions. **Green, yellow and red are left out on purpose**: they already mean normal, warning and delete.
- Tint background for tinted buttons is the fill at 13% (light) or 20% (dark).
- Applied with `.tint` on the root view and saved with `@AppStorage`; it stays on this device.

---

## 6. Type, spacing, corners and buttons

### Dynamic Type styles (D2Type)

| Style | Size / weight | Example |
|---|---|---|
| Large Title | 34 bold | Studio Mac |
| Title | 28 bold | Check the code, 68% |
| Title 2 | 22 bold | This code has expired. |
| Headline | 17 semibold | Studio Mac is asleep |
| Body | 17 regular | On your Mac, open the MacBridge menu |
| Subheadline | 15 regular | CPU, Connected · Wi-Fi |
| Footnote | 13 regular | User 31%, 48 min until full |
| Caption | 12 regular | Last 5 minutes |

Numbers use `.monospacedDigit()` so live values don't jump. At accessibility
sizes the grid is one column.

### Spacing and corners

| Token | Value | Use |
|---|---|---|
| `Spacing.tight` / `close` | 4 / 6 | A symbol and its text / parts of one control |
| `Spacing.related` | 8 | Between related items |
| `Spacing.row` / `medium` / `block` | 10 / 12 / 14 | Items in a row / groups / blocks in a card |
| `Spacing.section` | 24 | Sections, window and pairing-screen margins |
| `Spacing.cardsCompact` / `cardsRegular` | 12 / 16 | Between cards on iPhone / iPad |
| `Spacing.margin` | 16 | Screen margin and card padding |
| `minimumTarget` | 44 | Smallest touch target |
| `Radius.small` | 8 | Notes and placeholders inside a card or window |
| `Radius.tile` | 14 | Digits, small tiles |
| `Radius.message` | 22 | Message cards and banners |
| `Radius.card` | 26 | Cards |
| `Radius.sheet` | 38 | Sheets |

### Buttons (D6Buttons)

| Kind | Ordinary | Destructive |
|---|---|---|
| Carries it out (main action) | Filled with app colour, 50 pt high capsule: "Scan Code" | Solid red `critf`, white text: "Quit Xcode" |
| Starts it (row action) | Tinted (app colour at 12%), 44 pt capsule, text tone: "Open" | Tinted red `critt`, `crit` text: "Quit" |
| Menu or list item | "Rename Page" | Red text: "Delete Page" |
| Edit mode | Add Widget (plus) | Remove widget: red `minus.circle.fill` |

Rules:

- **Red means something stops, closes or is deleted:** Quit, Shut Down, Remove, Forget, Delete.
- **Solid red appears once**, on the button that carries the action out.
- **Cancel is never red.**
- In SwiftUI: `Button(role: .destructive)`; add `.tint(.red)` where the system wouldn't colour it.

---

## 7. Widgets

### Anatomy (D3Anatomy)

| Part | Rule |
|---|---|
| Title | SF Symbol and name, Subheadline |
| Primary value | One number, Title or larger; unit smaller |
| Secondary rows | Label left, value right, Footnote |
| Chart | Fills what is left. User and system differ in lightness; "up" series is dashed |
| Controls | 44 pt high, one row, always at the bottom |

### Sizes and grid

| Size | iPhone (2 columns) | iPad (4 columns) |
|---|---|---|
| Small | 1 column | 1 column |
| Medium | 2 columns (full width) | 2 columns |
| Large | Full row, taller | Full row (4 columns) |

Card heights in the prototype (pt): default 172 for small and medium; CPU large
340 (358 on the anatomy board); Sound Output small 172, medium 196, large 340
(250 on iPad); Open Apps 196; Builds Running 112–126; Test Results 152;
Simulators 150; Repositories 126. On iPad every non-large card is 212 tall.

### Widget list and sizes

"Offered" is what Add Widget and the resize handle allow (prototype catalogue,
which mirrors the Mac's catalog). "Drawn" is what the component board can render.
The first offered size is the one a new widget gets.

| Widget | Catalog description | Offered | Drawn | Content |
|---|---|---|---|---|
| CPU | Load now and over the last minutes | S, M, L | M, L (no S, 2026-12-26) | Ring with total %, User / System rows; M adds "Last 5 minutes" chart; L adds Idle and a labelled chart ("5 min ago", "Now", 0–100%) |
| Memory | Used, compressed, swap and pressure | S, M | M only (2026-12-26) | Bar with "83% Used", Used / Compressed / Swap; the pressure chip (Normal green, Warning orange, Critical red) at the trailing end of the title row (2026-12-26) |
| Network | Download and upload speed | S, M | S, M, L | Down MB/s, Up KB/s; M adds "Last 5 minutes" chart (up dashed) |
| Disk | Space used and free | S, M | S, M (no L, 2026-12-26) | "412 GB free", "Low" when under the warning level, "588 GB of 1 TB used"; has Options |
| Battery | Level, charging and time left | S, M | S, M (no L, 2026-12-26) | Figma WBattery (2026-12-26), same layout at both sizes, no app colour: title row with the level icon (battery.N, coloured) and a filled chip, green "Plugged in" with a bolt or orange "Unplugged" with a crossed bolt (small: a circle with the bolt only); "51%" large and heavy; the bar in the level colour (red ≤ 20%, orange ≤ 60%, green above); "Charging" / "Not charging" / "Fully charged", then grey "48 mins until full", "Power adapter" or "On battery · 3 h 10 mins left". Small leaves out "Power adapter" (the chip already says plugged in). Low Power Mode on: "Not charging • On battery" on one line and a full-width "Low power mode" bar in orange-tinted Liquid Glass (a filled orange capsule before iOS 26; status only). Updates the moment power or Low Power Mode changes |
| Now Playing | Play, skip, volume and mute | M | S, M | Art (60 pt), title and artist (scroll when long), Previous / Play-Pause (tinted glass) / Next (clear glass), round Mute, Volume slider. Nothing playing: music-note tile, "Not playing", "No music app is open", Open Music (spinner while opening) at the trailing edge, at least 12 pt from the text (2026-12-26); Music open but silent: "Music is open", Previous and Next dimmed. Same height in every state. Small: no art |
| Sound Output | Choose where the Mac plays sound | S, M, L | S, M (no L, 2026-12-26) | See below |
| Shortcuts | Run shortcuts on your Mac | S | S | Buttons (Start Focus, Lock Screen); each shows Running…, then Done |
| Open Apps | Open or quit apps | M | M | Rows: the app's icon (30 pt, as macOS draws it; `app.dashed` until it arrives; 2026-12-26), app, Running / Not running, Quit (red tinted) or Open. Running Apps rows have the same icon |
| Music Apps | Which music apps are open | S | S | Music Open, Podcasts Closed, Spotify Closed |
| Builds Running | Xcode builds in progress | M | M | Project, %, scheme and device, Succeeded |
| Test Results | Passed and failed tests | M | M | 214 passed, 2 failed, failing names; tap opens Failed Tests |
| Claude | Plan usage limits | S, M | S, M | 2026-12-26 (Figma AI cards): the Claude logo and "Claude" in the title row; per limit the percent used in large heavy type ("45%") with its icon at the trailing edge (5-hour: the limit glyph; weekly: `calendar.badge.clock`, label colour), a bar in the level's colour (green, orange from 75%, red from 90%; no app colour) and "Resets 7:00 PM" / "Resets Mon 11:30 PM" in grey. Small and medium are the same layout, medium wider. No large size (placed large cards show medium). States: "Waiting for Claude Code" (connected, no reply yet), "Not connected" |
| Antigravity | Gemini, Claude and GPT quota used | S, M | S, M | 2026-12-26: the Claude card's design with the Antigravity logo, for the model group closest to a limit, its short name ("Gemini") at the end of the title row. Percent used, like Claude, though Antigravity shows what's left. Free and AI Plus plans show only the weekly limit. States: "Checking Antigravity", "Antigravity CLI not installed", "Not signed in", "Couldn't read the quota", each with what to do on the Mac, centred in the card, text centred and up to 3 lines. Add Widget shows the Antigravity logo (Claude: the Claude logo) |
| Running Servers | Stop and restart dev servers | M, L | M, L | 2026-12-29, level 3: Developer list with 4 (M) or 9 (L) rows and "All N". Row: `network` tile, folder name, captions "node · :5173 · 2 h" and Network / This Mac, then Restart (glass capsule, only for servers started from a shell) and Stop (red text). Both ask on the device first. Option "Show all listening ports" lists apps' ports too. Empty: "No dev servers running." |
| Bluetooth | Connect and disconnect Mac Bluetooth devices | S, M, L | S, M, L | 2026-12-29, level 3: Small lists connected devices only (2 rows, no buttons); M 4 and L 9 rows of paired devices, connected first, with "All N". Row: the device-kind symbol in a tile, name, "Connected · 80%" / "L 80% · R 75% · Case 40%" / "Not connected", then Connect, or Disconnect (keyboards, mice and trackpads: red text, asks first). Bluetooth off or not allowed: headline and the Mac's message |
| Simulators | Boot or shut down simulators | M | M, L (3 or 8 rows, then "All N") | Rows with one glass capsule: Start while shut down, Stop (red text) while running, none while booting or shutting down (2026-12-26) |
| Repositories | Changes, ahead and behind | M | M | Repo, branch, "3 changes" / "No changes", ahead and behind counts |

### Sound Output widget (D7Output, WOutput, S21 boards)

New widget; needs CoreAudio on the Mac (list outputs, switch, per-output volume).
SF Symbols: `airplayaudio` (title), `desktopcomputer` (Mac speakers),
`headphones`, `hifispeaker`, `display`. No product pictures.

| Size | Shows |
|---|---|
| Small | The current output (name and kind, such as "Built-in") and a **Change** button that opens the full list |
| Medium | Three outputs, **always including the current one**, and an "All 5" button that opens the list |
| Large | Every output with its own volume slider. On iPad it takes the full row and lists outputs in two columns (adaptive `LazyVGrid`) |
| List sheet | `.sheet` with a fitted height titled "Sound Output". Stays open after a tap so you can hear the change and try another. Slider = volume of the chosen output. Last line: "Add speakers in the Mac's Sound settings." |

Behaviour and states:

- Rows are buttons with the `.isSelected` trait; a tick marks where sound plays now ("Playing here" for VoiceOver). The current row's icon tile is filled with the app colour (`soft` in dark); others use `ter`.
- **One tap switches, with no confirmation**, because it is easy to undo.
- **Switching:** the tapped row shows "Switching…" (about 1 s in the prototype).
- **Failed:** small shows "Couldn't switch"; rows show "Couldn't switch. Is it on?".
- **No volume:** some outputs (often HDMI) have no volume the Mac can set. Sound Output and Now Playing show "Volume is set on Wall Display" (the output's name) instead of a slider that does nothing.
- **Two outputs:** medium simply lists both, with no "All" button.
- Each output keeps its own volume, as on the Mac. If the current output disappears (AirPods taken away), sound falls back to the Mac speakers.

### Status chip and Mac messages (D5Status)

The chip is a capsule (30 pt, `ter` background, Subheadline medium) under the
title. When the Mac isn't connected, one message card sits above the last values,
which stay dimmed.

| State | Chip | Chip icon colour | Message title | Message body | Button | Symbol |
|---|---|---|---|---|---|---|
| Wi-Fi | Connected · Wi-Fi | Normal | | | | |
| USB | Connected · USB | Normal | | | | |
| Reconnecting | Reconnecting… | Secondary | (none: values go stale) | | | |
| Asleep | Asleep | Secondary | Studio Mac is asleep | MacBridge can't wake it; it reconnects when the Mac wakes. | | `moon.zzz` |
| Other account | In use by another account | Secondary | Studio Mac is being used by another account | Values return when you switch back to your account on the Mac. | | `person.2` |
| Paused | Sharing paused | Secondary | Sharing is paused on Studio Mac | Resume it from the MacBridge menu on the Mac. | | `pause.circle` |
| Offline | Not connected | Warning | Can't reach Studio Mac | Is it on and on the same network? If it moved to a new network, choose Share on This Network in its menu bar. | Try Again | `wifi.exclamationmark` |
| Update this app | Update needed | Warning | Update needed | Update this app. This device has version 1.4 and Studio Mac has 2.0. | Update | `arrow.triangle.2.circlepath` |
| Update the Mac | Update needed | Warning | Update needed | Update MacBridge on your Mac. Studio Mac has version 1.4 and this device has 2.0. | (none) | |

### Navigation bar and tab bar

- **At rest (3 buttons):** **Edit** (leading); Dashboards menu (label "Dashboards") and More (trailing, 2026-12-26). Once the status chip scrolls away, the status ("Connected · USB") is the navigation subtitle (iOS 26). More is labelled "More: Automations, Alerts, Settings" and has a badge counting unread alerts. Title is the Mac name, with the status chip and "Updated now" below.
- **In Edit:** Page menu (`rectangle.grid.1x2`, label "Page: rename, move, delete"), Add Widget (plus), and **Done**, the one prominent button.
- **Tab bar:** one tab per dashboard page (label "Pages"). With more than 5 pages the system puts the rest under a More tab.

---

## 8. Screen inventory

### 4 iPhone: pairing

| Board | Purpose | Key copy | Implementation note | Changed / added |
|---|---|---|---|---|
| Welcome | First screen | "Connect to your Mac" · "On your Mac, open the MacBridge menu and choose Pair a Device. Then scan the code." · "Seen nearby: Studio Mac" · **Scan Code** · Paste Pairing Link | ScrollView + `safeAreaBar` for the buttons, `.glassProminent` / `.plain`. Symbol `desktopcomputer`. "Seen nearby" is information, not a button. | |
| Welcome, Mac on the cable | Cable detected | Card: "Studio Mac is connected by cable" · "Pair without a code. You'll confirm on the Mac." · Pair over USB; then Scan Code, Paste Pairing Link | USB card uses `cable.connector`. Scan Code stays the main button, because the cable may belong to another Mac. | Added |
| Scanner | Camera | "Point at the code on your Mac." · Paste Pairing Link · Close | `.fullScreenCover` with `DataScannerViewController` (QR only). Close: `xmark`. Light haptic when the code is found. Paste is always there. | |
| Scanner, camera unavailable | No camera access | "Camera isn't available" · "Allow camera access in Settings, or copy the pairing link on your Mac and paste it here." · **Paste Pairing Link** · Open Settings | `ContentUnavailableView`, `video.slash`. Paste leads, because it always works. | New wording (brief gave none) |
| Connecting | Network handshake | "Connecting to Studio Mac…" · Cancel | `ProgressView`, `desktopcomputer` and `iphone`. Over 10 s it becomes the "Couldn't reach" problem. | |
| Check the code | Short code check | "Does your Mac show the same code?" · 4 8 2 9 1 3 · "Approve it on your Mac." · "Waiting… (1:48)" · Cancel | No Approve button on purpose: approval only happens on the Mac. VoiceOver reads digits one by one ("4 8 2, 9 1 3"). `.monospacedDigit()`. Countdown from 2:00. | |
| Paired | Success | "Paired with Studio Mac" | `checkmark.circle.fill`, success haptic, about 1 s, then the dashboard. | |
| Not a code | Problem | "That isn't a MacBridge pairing code." · Scan Again · OK | One template for all problems: `ContentUnavailableView`, icon, message, two buttons. `qrcode`. | |
| Code expired | Problem | "This code has expired." / "Ask the Mac for a new one." · Scan Again · OK | `clock.badge.exclamationmark`. The two sentences become a title and a line below. | |
| Not allowed | Problem | "The Mac didn't allow this device." · Scan Again · OK | `desktopcomputer.trianglebadge.exclamationmark`. No blame: the person at the Mac chose this. | |
| Couldn't verify | Problem | "Couldn't verify this Mac." / "Make sure you scanned the code on your own Mac's screen." · Scan Again · OK | `exclamationmark.shield`, the only orange icon here (it is about safety). | |
| Couldn't reach | Problem | "Couldn't reach Studio Mac." / "Make sure this device is on the same network as the Mac." · Scan Again · OK | `wifi.exclamationmark`. | |
| Cable lost | Problem | "Lost the cable connection to Studio Mac." / "Check the cable, keep MacBridge open on both devices, and try again." · **Pair over USB** · OK | `cable.connector.slash`. | Changed: button is Pair over USB, not Scan Again |
| Local Network off | Permission | "MacBridge can't reach your Mac" · "Local Network access is off for MacBridge." · Open Settings | Full screen before pairing. After pairing, the same words appear as a message card above the dimmed dashboard. | |

### 5 iPhone: dashboard and editing

| Board | Purpose | Key copy | Implementation note | Changed / added |
|---|---|---|---|---|
| Activity (+ dark) | Page 1 | Title "Studio Mac", chip "Connected · Wi-Fi", "Updated now"; CPU (M), Memory, Battery, Network, Disk (S) | `TabView`, one tab per page, `NavigationStack`, `LazyVGrid`. Badge on More counts unread alerts. | Change: Page and Add moved into Edit; 3 toolbar buttons at rest instead of 5 |
| Controls (+ dark) | Page 2, over USB | Now Playing (M), Music Apps, Shortcuts (S), Open Apps (M) | Quit is red because it can lose work: `Button(role: .destructive)`, `.tint(.red)`. It asks first (screen 13); Open doesn't. System Slider and buttons draw their own glass while touched. Every button ≥ 44 pt. | |
| Developer (+ dark) | Page 3 | Builds Running, Test Results, Simulators, Repositories (all M) | Passed and failed use a tick and a cross as well as colour. Tap a failing test for its message. | |
| Reconnecting, old values | Stale | Chip "Reconnecting…", "Updated 25 s ago" | Values at 42%, VoiceOver "old value", titles full strength, controls disabled. | |
| Controls with Sound Output (+ dark) | Sound Output, medium | Rows with tick, "All 5" | List of buttons with `.isSelected`. One tap switches, no confirmation. Shows three outputs, always including the current one. | Added (new widget) |
| All outputs (+ dark) | List sheet | "Sound Output" · "Add speakers in the Mac's Sound settings." | `.sheet`, fitted height; stays open after a tap. Slider = chosen output's volume. | Added |
| No volume on this output | HDMI case | "Volume is set on Wall Display"; small "Couldn't switch", "Switching…" | Now Playing and Sound Output say where to change it instead of a dead slider. | Added |
| Large and small sizes | Sizes | Large: every output with volume; Small: current + Change | Symbols `airplayaudio`, `desktopcomputer`, `headphones`, `hifispeaker`, `display`. | Added |
| Edit mode | Editing | Red remove buttons; handles; Page, Add, Done | Each card has a red `minus.circle.fill` and, if it has more than one size, a handle on its lower-right corner. Drag the handle to resize, drag the card to move. Page and Add appear only here. Done is the one prominent button. | Changed: moves Page and Add back into Edit |
| Add Widget | Catalog sheet | "Add Widget" · search · rows with name and description · "Added" for widgets already on the page · "No widgets match." | `.sheet` with `.medium` and `.large` detents, `List` + `.searchable`. Titles and descriptions come from the Mac's catalog. Adding keeps the sheet open so several can be added. | |
| Page menu | Page actions | Edit Page · New Page (dimmed at 4 pages, "4 of 4 pages used") · Move Page Earlier · Move Page Later · Delete Page (red) | `Menu` on `rectangle.grid.1x2`. Delete asks with `.confirmationDialog`. | |
| Empty page | No widgets | "Empty page" · "Tap Edit, then Add Widget." · Add Widget | `ContentUnavailableView`. | Added: Add Widget button that does both steps; the sentence stays to teach the usual route |
| Long press on a card (not editing) | Card menu | Remove Widget, red with `trash` (2026-12-26). Edit mode keeps its remove badge | | |
| Widget no longer offered | Missing widget | "Needs attention" · "Studio Mac no longer offers Fan Speed. It may come back after a MacBridge update on the Mac." · Remove Widget | `exclamationmark.triangle`. The card keeps its place and names the missing widget. | |
| Resizing: small to medium (+ dark) | Resize | (handle only) | Like a Home Screen widget. The card follows the finger, other cards make room, a dashed outline shows where it lands. Settles on the nearest size, light haptic at each change (`.sensoryFeedback(.selection)`). VoiceOver: handle is adjustable; swipe up/down changes size. | Added |
| Resizing: medium to large (+ dark) | Resize | | On iPhone medium and large are equally wide, so pulling **down** makes it large. Pushing the corner up and in takes it back to small. | Added |
| Moving a widget | Move | | Drag the card itself; on touch, hold a moment first so the page can still scroll. Replaces the arrow buttons. VoiceOver keeps "Move Earlier" and "Move Later" custom actions. | Changed: replaces arrow buttons |
| Widget options | Per-widget options | "Disk Options" · Done · Disk: Macintosh HD · "Show free space first" · "Warn when free space is under 50 GB" (slider 10–200) · "Options are saved with this dashboard." | Tap a card in Edit to open its options. Only allowed parts: picker, toggle, slider. The preview updates live. | Added |
| Dashboards menu | Switch and manage | My Dashboard (ticked) · Desk iPad · Build Watch · New Dashboard · Rename · Duplicate · Export · Import · Delete Dashboard (red) | `Menu` with a `Picker` for switching, then actions. Export uses `ShareLink`, Import uses `.fileImporter`. | |
| Changed elsewhere | Notice | "This dashboard was changed on another device. The newer version is shown." · OK | Notices push the grid down and never cover a value. One at a time; VoiceOver announces them. They stay until OK. | |
| Connect to edit | Notice | "Connect to the Mac to change dashboards." · OK | Shown when Edit or a dashboard action is tried while not connected. | |
| Wrong file | Notice | "That file isn't a MacBridge dashboard." · OK | After Import. | |
| Welcome, largest text | AX5 | Welcome copy | Everything scrolls, left-aligned, no truncation. | |
| Activity, largest text | AX5 | "Connected" / "Wi-Fi" stacked; "CPU 42%", "User 31%"… | See section 10. | |

### 6 iPhone: Mac states and settings

| Board | Purpose | Key copy | Implementation note | Changed / added |
|---|---|---|---|---|
| Mac asleep | State | See status table; "Updated 12 min ago" | One message card above the last values, which stay dimmed. `moon.zzz`. | |
| Another account | State | | `person.2`. | Added: second line saying when values return |
| Sharing paused | State | | `pause.circle`, same mark as the Mac's paused menu-bar icon. | Added: where to resume it |
| Can't reach the Mac | State | Try Again | `wifi.exclamationmark`. The only state with Try Again, as it's the only one where trying helps. | |
| Update this app | State | Update | `arrow.triangle.2.circlepath`. Names what to update and gives both versions. The design says it opens the App Store; this project has no App Store build, so point it at the reinstall route instead. | |
| Update the Mac | State | (no button) | No button, because the update happens on the Mac. | |
| Identity changed (+ dark) | Security stop | "Studio Mac's identity has changed" · "This happens after MacBridge is reinstalled or moved to a new Mac. It can also mean another computer is pretending to be your Mac." · "To keep using it, pair again from the Mac." · **Pair Again** · Remove This Mac | `.fullScreenCover` that can't be swiped away. Two Macs and a question mark, no red alarm. No "connect anyway". No live values. | |
| Removed by the Mac | Unpaired | "Studio Mac removed this device" · "To connect again, pair from the Mac." · Pair Again · OK | `ContentUnavailableView`, `desktopcomputer` with a slash. OK goes to Welcome. | |
| Confirm quitting an app | Confirm | "Quit “Xcode” on Studio Mac?" · "This happens on Studio Mac. Unsaved work in the app may be lost." · **Quit Xcode** (solid red) · Cancel | `.sheet`, fitted height; Face ID runs after the red button. | Changed: Confirm becomes "Quit Xcode", so the button says what it does |
| Sending | Action in flight | Row: "Xcode Running · Quitting…" | The tapped row changes in place: `ProgressView`, then the result. Nothing else moves. | |
| Done | Action result | Row: "Xcode Not running · Done" | Checkmark for 2 s, then the row shows its new state. | |
| Failed, with the reason | Action failure | Row "Failed"; under the dashboard: "Couldn't quit Xcode. It has unsaved changes and is waiting for an answer on Studio Mac." | The line stays until the next action. | |
| Automations | List | Sections "Automatic" and "Run by hand"; rows such as "Start of the day · Every day at 09:00 · Today at 09:00", "Quit apps at night · Every day at 23:30 · Failed yesterday", "Clean build · Runs when you tap Run · Failed today at 08:41 · Run"; "Run History"; + (New automation) | `List` with `Toggle` for automatic ones and a Run button for manual ones. Last result: tick or triangle plus words. While running: "Running…". | |
| Run history | History | "Today" / "Yesterday"; "Clean build 08:41 — Xcode wasn't running."; "Quit apps at night 23:30 — Pages had unsaved changes and stayed open." | Failures say what happened in one sentence. Times follow the device's 24-hour setting. | |
| Alerts | Alerts | "Read All"; "Tests failed 10:24 — 2 of 216 tests failed in Harbor."; "Memory pressure is high — Studio Mac is using 15.1 of 16 GB."; "Build finished — Harbor built in 1 min 48 s."; "Disk almost full — 42 GB free on Backup."; "Mac restarted — Studio Mac is connected again." | Unread: dot, bold title, VoiceOver "Unread". Swipe to mark read or delete ("Swipe left to delete."). Empty: "No alerts" · "Finished builds, failed tests and warnings appear here." | |
| Settings (+ dark) | Settings | Sections: **Mac** (Name Studio Mac, MacBridge 2.0, macOS 27.1, Forget This Mac in red) · **Appearance** (System Default / Light / Dark; App Colour + name; footer "Changes buttons, charts and controls. Warnings and delete buttons keep their own colours.") · **This device** (App version 2.0 (214), Key storage Secure Enclave, Build expires 31 Dec 2026; footer "Your pairing key never leaves this device.") · Prepare Diagnostics ("You can read the file before you share it.") | `Form` in a `NavigationStack`, opened from More. Appearance comes first (after the Mac section) because people look for it. System follows the device: `.preferredColorScheme(nil)`, `.light`, `.dark`. App colour: `.tint` on the root view, `@AppStorage`. Both change straight away and stay on this device. Prepare Diagnostics → "Preparing…" → **Share Diagnostics** (`ShareLink`). | Added: Appearance and App Colour |
| Forget This Mac | Confirm | "Forget Studio Mac?" · "This removes its dashboards from this device. To connect again, pair from the Mac." · Cancel · Forget (red) | `.alert` with a destructive role. Says what is lost and how to undo it. | |
| Blue, light | App colour | | Each colour: exact fill (here `#007AFF`) and a text tone. | Added |
| Black, light / Black becomes White, dark | App colour | Name shows "White" in dark | Quit stays red with every app colour. | Added |
| Orange, light | App colour | | Dark text on orange fills (7.8:1). | Added |
| Purple, dark / Pink, dark, chosen in Settings | App colour | | Purple and pink are additions; no green, yellow, red. | Added |
| Expires in 5 days | Banner | "This build stops working in 5 days" · "Reinstall it from your Mac to renew." · How | Shows from 7 days, once a day until 2 days are left. How opens Renew This Build. | Changed: the script name moved behind How, which shows `scripts/install-ios.sh` with a Copy button |
| Expired | Full stop | "This build has expired" · "Reinstall it from your Mac to keep using MacBridge. Your pairing and dashboards stay on this device." · `scripts/install-ios.sh` + Copy ("Copied") | Full screen, no way past it. Verify "Your pairing and dashboards stay" holds for a reinstall before shipping this line. | |

### 7 iPad

| Board | Purpose | Key copy | Implementation note | Changed / added |
|---|---|---|---|---|
| iPad landscape (+ dark) | Sidebar layout | Sidebar: Studio Mac, "My Dashboard", Activity, Controls, Developer; then Automations, Alerts (badge 2), Settings; toolbar Edit; Hide sidebar | `TabView` with `.tabViewStyle(.sidebarAdaptable)`. Automations, Alerts and Settings move into the sidebar, so the More button goes away on iPad. 4 columns. | Added |
| iPad portrait, top tabs | Sidebar closed | Top tabs Activity · Controls · Developer; Edit; More | The same `TabView` with the sidebar closed. The first button opens the sidebar ("Show sidebar"). Still 4 columns. | |
| iPad Controls with Sound Output (+ dark) | Sound Output | | Large takes the full row and lists outputs in two columns (adaptive `LazyVGrid`). Medium shown below for comparison. | Added |
| iPad Settings (+ dark, blue) | Settings | Same as iPhone | Opened from the sidebar. Form keeps a readable width of 640 pt and scrolls. | |
| iPad edit mode | Editing | Page, Add Widget, Done | Same handle and drag as iPhone, with a pointer too. Arrow keys move the focused card, Shift + arrow keys resize it, Delete removes it. | Added |
| iPad: resizing (+ dark) | Resize | | Small is one column, medium two, large the full row. The width decides here, so pull **sideways**. | Added |
| iPad Add Widget | Catalog | Same list as iPhone, with "Add Now Playing" etc. buttons | A form sheet. | |
| Menu bar with shortcuts | Keyboard | See section 10 | `.commands` with `CommandMenu`, shown in the iPadOS menu bar and when ⌘ is held. | Added: ⌘1–⌘9 and ⇧⌘A |
| Two window sizes | Stage Manager | | See section 10. | Added |

---

## 9. Prototype-only flows

These steps exist in the interactive prototype but not yet on the screen pages.
They are to be built as in the prototype.

### USB confirm step

After **Pair over USB**, the Connecting screen runs, then (instead of the code):

- Title: "Confirm on your Mac"
- Body: "Choose Allow on Studio Mac. No code is needed over the cable."
- Status: "Waiting… (1:48)" (countdown from 2:00)
- Button: Cancel (back to Welcome)
- The Mac shows: "On Studio Mac: allow this device?" with **Don't Allow** and **Allow**. Allow → Paired; Don't Allow → "The Mac didn't allow this device."

### Face ID moment

After the solid red button in the confirm sheet (for example **Quit Xcode**),
a small centred "Face ID" status pop-up appears for about 1 s, then the action
runs and the row shows Quitting… → Done or Failed. The sheet closes first.
Escape does not dismiss it.

### Failed Tests

Tapping the Test Results widget (outside Edit) opens a sheet:

- Title: "Failed Tests", Close button
- Header: "Harbor" · "2 of 216 failed"
- Rows with a red cross ("Failed"): "testReconnectAfterSleep" — "Timed out after 10 s waiting for the connection."; "testRejectsExpiredCode" — "Expected an expired-code error, but pairing went ahead."

### Renew This Build

Opened from **How** on the expiry banner. Sheet titled "Renew This Build":

1. "Connect this device to your Mac with a cable."
2. "In the MacBridge folder on the Mac, run this script:" `scripts/install-ios.sh` with a Copy button (shows "Copied" for about 2 s).
3. "Open MacBridge here again."

### New Automation

Opened from the + button ("New automation") on Automations. Sheet titled
"New Automation", footer "Start from an example. You can change it later."
Templates, each with an add button that turns into "Added":

| Template | Trigger line | Symbol |
|---|---|---|
| Lock when I leave | When this device is out of range | lock |
| Quiet evening | Every day at 21:00 | moon |
| Battery is full | When charging reaches 100% | battery |

A new automation joins "Automatic", switched on, with last result "Not run yet".

### Other prototype copy

| Where | Copy |
|---|---|
| New Dashboard | Title "New Dashboard", name field (default "Dashboard N"), Cancel / Create |
| Rename Dashboard | Name field, Cancel / Rename |
| New Page / Edit Page | Sheet: Close · "New Page" with "Page N of 4" (or "Edit Page") · Add (or Save). 68 pt tile with the icon in the app colour, name field (default "Page N", up to 20 characters), "Icon: Grid", 70 icons in Everyday, Mac and devices, Media, Work, Home and life. "Search icons" is the system search field in the bottom toolbar (iOS 26; under the title before). No match: "No icons found" · "Try another word, such as chart, music or home." |
| Delete dashboard | "Delete “My Dashboard”?" · "Its pages and widgets are removed on every device paired with this Mac." (only one: "This is your only dashboard. MacBridge starts a new, empty one.") · Cancel / Delete |
| Delete page | "Delete “Activity”?" · "Its 5 widgets are removed from this dashboard." (only one: "This is the only page. An empty one takes its place.") · Cancel / Delete |
| Duplicate | New dashboard named "<name> copy", placed after the original |
| Export done | Notice: "“My Dashboard” was saved to Files." · OK |
| Diagnostics shared | Notice: "The diagnostics file was shared." · OK |
| Remove This Mac (identity screen) | "Remove Studio Mac?" · "This removes its dashboards from this device. To connect again, pair from the Mac." · Cancel / Remove |
| Edit while disconnected | Opens the "Connect to the Mac to change dashboards." notice instead of Edit |

### Editing details from the prototype

- On touch, hold about 0.25 s before a card lifts for moving; moving more than 8 pt during the hold cancels it so the page scrolls instead.
- A lifted card scales to 1.03 with a deeper shadow; other cards slide to their new places (about 0.3 s ease-out). The page auto-scrolls when dragging near the top or bottom edge.
- Releasing a resize animates the card into its settled size (about 0.3 s). Tapping the handle without dragging steps to the next size.
- The resize handle is a 48 pt round target with an accent arc; VoiceOver: adjustable, label "Resize CPU", value "Small", "Medium" or "Large".
- Reduce Motion: no sliding; cards jump to place.
- Escape closes the open sheet, or leaves Edit when no sheet is open.

---

## 10. Keyboard, windows and largest text

### Keyboard shortcuts (iPad, P19Menu)

Shown in the iPadOS menu bar (View menu) and in the ⌘-hold overlay.

| Command | Shortcut | Source |
|---|---|---|
| Edit Dashboard | ⌘E | Brief |
| Add Widget… | ⇧⌘A | Added |
| Previous Page | ⌘[ | Brief |
| Next Page | ⌘] | Brief |
| Go to page 1–9 (Activity, Controls, Developer…) | ⌘1 to ⌘9 (current page ticked) | Added |
| Hide Sidebar / Show Sidebar | ⌃⌘S | System |

In Edit with a card focused: arrow keys move it, Shift + arrows resize it,
Delete removes it, Return opens its options.

### Window sizes (Stage Manager, P20Windows)

| Window width | Layout |
|---|---|
| Under 600 pt | 2 columns and the bottom tab bar: exactly the iPhone layout (More button returns) |
| 600 pt and up | 4 columns with top tabs; sidebar available from the first toolbar button |
| 1000 pt and up | The sidebar can stay open beside the dashboard |

### Largest text size (AX5, S20 boards)

- Everything scrolls, left-aligned, with no truncation.
- The grid becomes **one column**; label and value stack instead of sitting side by side.
- The CPU ring becomes a bar, and small charts are dropped.
- Toolbar and tab bar text don't grow; holding them shows the large-content viewer (`.accessibilityShowsLargeContentViewer()`).
- The status chip splits into two lines ("Connected" / "Wi-Fi").
