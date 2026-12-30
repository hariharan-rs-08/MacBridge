# Design brief: Running Servers and Bluetooth widgets

A brief to paste into Claude Design to design two new MacBridge widgets.
It assumes the identity, colours and screens already in `design-spec.md`.

**How to use it**

1. Paste everything below the line into Claude Design.
2. Attach screenshots of the current app for reference, light and dark:
   - Running Apps (medium);
   - Simulators (medium);
   - Sound Output (small, medium, large);
   - Now Playing (medium);
   - one confirmation sheet (Quit an app).
3. Ask for one widget at a time if the first answer gets crowded: Running
   Servers first, then Bluetooth.

---

## Context

**MacBridge** turns an iPhone or iPad into a live dashboard and control
panel for a Mac. It is private and local: no account, no cloud, with an
encrypted connection over Wi-Fi or USB. The Mac app is a menu-bar agent;
the iPhone and iPad app (the "companion") shows widgets the Mac describes.

It should feel like a first-party Apple utility: calm, precise and dense
without clutter, with plain language ("Connected · 80%", never "HFP link
up").

Two new widgets are built and working; their look is a first draft. Please
design them properly:

1. **Running Servers:** the dev servers running on the Mac (node, python,
   postgres…), with Stop and Restart.
2. **Bluetooth:** the Mac's paired Bluetooth devices, with Connect and
   Disconnect and battery where the device reports it.

## Constraints

**Platform and look**
- iOS and iPadOS 26, with Liquid Glass buttons. Light and dark mode.
- SF Symbols only. There are no product pictures, device photos or brand
  logos (the AI widgets' built-in logos are the one exception and don't
  apply here).
- Dynamic Type up to the accessibility sizes, VoiceOver labels, sufficient
  contrast, and nothing shown by colour alone.

**Widgets are made from building blocks.** The Mac sends each widget as
data; the app draws it from these native parts. A design must be
expressible with them. If something you want needs a new part, show it as
a separate, clearly marked proposal with the reason.

| Group | Building blocks |
|---|---|
| Layout | Vertical or horizontal stack; a stack whose last item hugs the trailing edge; a stack centred in the card; grid; spacer. Any stack can show only when an option, a state value or a row field matches |
| List | Rows from the Mac, a row limit, an empty text, and an "All N" button that opens the full list in a sheet; a row can be a button |
| Row | Leading icon (SF Symbol in a small rounded tile, the symbol name can come from the row), title, up to two captions under it, then buttons at the trailing edge |
| Display | Text (title, headline, subheadline, body, footnote, caption), value (number with unit, or text, can scroll when long), large display number, progress bar (coloured by level), gauge, chart, badge (also as a chip at the end of the title row), SF Symbol (can take a level colour) |
| Buttons | Text button as a glass capsule; icon button as a glass circle; one tinted (prominent) glass button per group. Destructive buttons have red text. A button can show a progress label ("Stopping…") while the Mac works |
| Input | Toggle, slider, stepper, picker with fixed options |
| Options | Per-widget settings in a sheet (toggle, picker, slider) |

**Colours** come only from:
- the app colour (the person picks it);
- the levels normal (green), warning (orange) and critical (red);
- the system label colours.

There are no arbitrary colours.

**Card anatomy.**
- Title: an SF Symbol and the name, in Subheadline.
- Primary value: Title or larger.
- Secondary rows: Footnote.
- Controls are 44 pt high and sit at the bottom.

**Buttons.**
- Red means something stops, closes or is lost: Stop, Disconnect an input
  device, Quit.
- Cancel is never red.
- Solid red appears only once, on the confirmation sheet's button that
  carries the action out.

**Sizes.**

| Size | iPhone (2 columns) | iPad (4 columns) |
|---|---|---|
| Small | 1 column | 1 column |
| Medium | 2 columns | 2 columns |
| Large | Full row, taller | Full row |

Cards are about 172 pt tall for small and medium and about 340 pt for
large; on iPad every non-large card is 212 pt.

**Confirmation.** Risky actions open a native confirmation sheet with
Face ID, then the button shows its progress label. Write the sheet's
title, body and button for each.

## Widget 1: Running Servers

**Purpose.** The servers started for development, at a glance. Stop a
forgotten one, or restart one that's stuck, without going to the Mac.

**Where.** On the Developer page, next to Simulators, Test Results and
Repositories. Sizes today are medium and large; propose a small one if it
earns its place (for example, the count and the newest server).

**What the Mac knows about each server**

| Field | Example | Notes |
|---|---|---|
| Name | `my-app` | The folder it runs in. When that's the home folder, the program's name (`postgres`) |
| Program | `node`, `python3`, `postgres`, `java` | |
| Ports | `:5173`, `:5173, :24678` | One or more |
| Scope | Network / This Mac | Network: other devices on the Wi-Fi can reach it; This Mac: localhost only |
| Age | just started, 12 min, 2 h, 3 d | |
| Can restart | yes / no | Yes when it was started from a terminal; no for background services (`brew services`) |

Possible but not sent today (say if the design needs them): CPU and memory
per server, and the full command line (`npm run dev`).

**Actions**
- **Stop:** destructive and confirmed with Face ID. It stops the server and
  the command that started it.
- **Restart:** confirmed with Face ID, only when "can restart" is true. The
  server stops, then its command runs again in a new Terminal window on
  the Mac (the person can see its output there).
- **Option:** "Show all listening ports" adds apps' and macOS's own ports.
  Show how the card makes clear which mode it's in.

**States to design**
1. Medium with 2 servers: one on the network that can restart, and one
   started by brew services that can only stop.
2. Medium with 7 servers: 4 rows and "All 7".
3. Large with 9 rows, and the "All N" sheet.
4. Empty: "No dev servers running." Is there a useful hint?
5. Stopping (progress label), then the row disappears.
6. Restarting: the row disappears and returns a few seconds later with a
   new age. How does the card make that feel like one server, not two?
7. Failed: "Couldn’t stop my-app. That server is no longer running."
8. Not allowed: the device lacks "Quit apps and stop servers". The list
   shows, but there are no buttons.
9. "Show all listening ports" on, with apps such as IntelliJ, Postman and
   Figma in the list.
10. Confirmation sheets for Stop and Restart.
11. The largest accessibility text size, medium card.

**Questions to answer in the design**
- Two text buttons per row (Restart, Stop) are wide on a medium iPhone
  card. Are icon buttons better here (`arrow.clockwise`, `stop.fill`)? Or
  one button with a menu?
- Should the port be the row's title (`:5173`), since that's what
  developers remember, with the folder as the caption?
- How should Network and This Mac show: a caption, a chip or a symbol
  (`network` / `laptopcomputer`)?
- Should one icon fit all servers, or one per kind (web, database, other)?
  The Mac can tell the program apart, so it can send a symbol per row.

## Widget 2: Bluetooth

**Purpose.** Which devices are connected to the Mac, how much battery they
have, and a quick way to move headphones to the Mac or let them go.

**Where.** On the Controls page with Sound Output and Now Playing. Sizes:
small, medium and large.

**What the Mac knows about each device**

| Field | Example | Notes |
|---|---|---|
| Name | "OnePlus Nord Buds 3 Pro", "Magic Keyboard" | |
| Kind | headphones, speaker, keyboard, mouse or trackpad, game controller, phone, computer, other | Symbols today: `headphones`, `hifispeaker`, `keyboard`, `computermouse`, `gamecontroller`, `iphone`, `laptopcomputer`, `dot.radiowaves.left.and.right`. Suggest better ones (for example `airpods`, `magicmouse`) where SF Symbols has them |
| Connected | yes / no | Connected devices come first |
| Battery | `80%`, or earbuds `L 80% · R 75% · Case 40%` | Only some devices report it, and only while connected. Magic accessories and AirPods do; many speakers don't |

There is also Bluetooth's state: ready, off, or not allowed (macOS asks
the person to allow Bluetooth for MacBridge once).

**Actions**
- **Connect:** a device that is paired but not connected. It must be on
  and nearby; it takes up to 10 s.
- **Disconnect** (headphones, speakers and others): immediate, with no
  confirmation, because it's easy to undo.
- **Disconnect keyboard, mouse or trackpad:** destructive and confirmed
  first, because the Mac may be left without input.
- **Not possible:** turning Bluetooth on or off, or pairing new devices
  (macOS has no public way). The card must not suggest it can.

**States to design**
1. Small: the connected devices only. What fits in 1 column: two names
   with battery? One device with a big battery number?
2. Medium: 4 rows (2 connected, 2 not), then "All 9".
3. Large, and the "All N" sheet.
4. Battery:
   - one level;
   - earbuds' left, right and case;
   - low battery (20% or less in critical red);
   - no battery reported.
5. Connecting… (up to 10 s), then Connected; and failed: "Couldn’t
   connect. Make sure the device is on and nearby."
6. Disconnect on headphones: immediate, with its progress label.
7. Disconnect on a keyboard: the confirmation sheet.
8. Nothing connected, and no paired devices.
9. Bluetooth off: "Bluetooth is off on the Mac."
10. Not allowed: "Allow Bluetooth for MacBridge in System Settings ›
    Privacy & Security on the Mac."
11. Not allowed to control: the device lacks "Media and Bluetooth
    control". The list shows without buttons.
12. The largest accessibility text size.

**Questions to answer in the design**
- Battery as text ("80%"), as a level-coloured bar, or with a
  `battery.75percent` symbol? Earbuds have three levels; keep the row calm.
- Should a not-connected row be dimmed, with Connect as its only strong
  element?
- Should the device row be the button (tap to connect or disconnect, as
  Sound Output's rows switch with one tap)? Or keep a separate button so a
  stray tap doesn't drop the keyboard?
- How does this card sit next to Sound Output, which also lists
  headphones, without the two looking like duplicates?

## Deliverables

For each widget:

1. **Cards.** Every size it offers, on iPhone and iPad, in light and dark.
2. **States board.** The numbered states above.
3. **Sheets.** The "All N" sheet, the confirmation sheets and the options
   sheet (Running Servers).
4. **Spec table.**
   - Per element: the building block, SF Symbol, text style, colour token
     (app colour, level, or label colours), sizes in pt and spacing.
   - Row heights and the number of rows per size, with the 172 / 212 /
     340 pt card heights.
5. **Copy.** Every string: titles, captions, empty texts, progress labels,
   failure texts, and confirmation titles, bodies and buttons.
6. **VoiceOver.**
   - A label for each row and button, for example "Magic Keyboard,
     connected, battery 64 percent. Disconnect, button".
   - What a row reads when it has no battery.
7. **New building blocks.** Anything that needs one, kept apart from the
   rest, each with why it's worth it.
