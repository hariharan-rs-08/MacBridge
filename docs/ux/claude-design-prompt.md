# MacBridge design prompt (logo, then iOS screens)

A brief to paste into Claude when designing MacBridge's identity and its
iPhone/iPad app. It has two stages:

1. Paste **Project context** and **Stage 1: Logo**. Pick a direction.
2. In the same conversation, paste **Stage 2: Screens**, naming the logo
   direction you chose.

Attach current screenshots of the app if you have them (Simulator: `xcrun
simctl io booted screenshot shot.png`; demo screens: launch with `-demo
welcome|awaiting|problem|connected|reconnecting|asleep|unreachable|update|identity|removed`).

---

## Project context

**MacBridge** turns an iPhone or iPad into a secure, customisable control
panel and live dashboard for a Mac. It has two apps:

- **The Mac app**: a menu-bar agent (no Dock icon) that shares the Mac's
  activity and controls with paired devices.
- **The iPhone/iPad app** (the "companion"): shows the Mac's dashboards and
  controls. This is the app you are designing screens for.

**Who it's for**
- Mac power users: CPU, memory, disk and network at a glance; volume and
  media; launching apps; a desk-side iPad as a control panel.
- Apple developers: Xcode build and test results, simulators, Git status of
  their repositories, without bringing Xcode to the front.
- Automation fans: buttons and schedules that run Mac actions.

**What makes it different (the feeling to convey)**
- **Private and local.** No account and no cloud. The devices talk directly
  over the local network or a USB cable, encrypted end to end.
- **Trust you can see.** Each device is paired once, by scanning a code or
  over a cable, and approved on the Mac after comparing a 6-digit code.
  Every device has its own permissions, and the Mac can remove it at any time.
- **Native, not a web page.** It's built with SwiftUI and SF Symbols and
  follows Apple's Human Interface Guidelines.
- **Live.** Values stream in every second or two. Old values are dimmed,
  with "Updated N s ago".

**Product principles**
- It should feel like a first-party Apple utility: calm, precise and
  information-dense without clutter.
- Use plain language, never jargon ("Connected · USB", not "TLS session
  established").
- Security moments are clear without being alarming.
- Accessibility is part of the design from the start: Dynamic Type up to
  the largest sizes, VoiceOver labels, sufficient contrast, and nothing
  shown by colour alone.

**Technical constraints the design must respect**
- **Platform:** iOS and iPadOS 18 and later; the target look is iOS 26+
  (Liquid Glass toolbars, tab bar and sheets). Light and dark mode.
- **Widgets aren't drawn freely.** The Mac sends each widget as data, and the
  app draws it from a fixed set of native building blocks. A widget design
  must be expressible with these:

  | Group | Building blocks |
  |---|---|
  | Layout | stack, grid, section, page, spacer |
  | Display | text, value (number with unit), gauge, chart (line, bar, area), list, table, badge, SF Symbol, progress |
  | Input | button, toggle, slider, stepper, picker (fixed options) |
  | Feedback | inline status, empty state |

  Colours on a widget come only from thresholds (normal, warning,
  critical) and the app's accent colour. A widget has no custom fonts,
  images or arbitrary colours.
- **Widget sizes:** small (1 column), medium (2 columns) or large (full
  row). The grid has 2 columns on iPhone and 4 on iPad.
- **No logo or artwork inside widgets**, and no web views.
- **The name "MacBridge" and Apple trademarks:** don't use the Apple logo,
  Apple product imagery or Apple's own app-icon designs (Finder, Settings,
  Activity Monitor). The icon must be original.

---

## Stage 1: Logo

Design the MacBridge logo and app icon.

**Idea to express:** a trusted, private link between a Mac and an iPhone
or iPad, which might be a bridge, a link, a handshake, a pairing or a
"window into the Mac". It is a calm utility, not a social or gaming app.
Prefer one strong, simple shape over illustration.

**Deliverables**
1. **3–4 distinct concepts**, each with a one-line rationale. Show each
   as an iOS icon at 1024 pt and at 60 pt (home screen), so legibility at
   small size is visible.
2. For the chosen concept:
   - **iOS/iPadOS app icon** in Apple's layered style (foreground and
     background layers), with **light, dark and tinted** variants.
   - **macOS app icon** (the same mark, rounded-square macOS shape).
   - **Menu-bar icon** for the Mac: monochrome template, readable at 16–22 pt,
     plus a variant for "sharing paused" (for example a slash or hollow form).
   - **Wordmark** "MacBridge" next to the mark, horizontal, using SF Pro or
     a similarly neutral sans serif.
   - **Accent colour** for the app (one colour, with light/dark values and
     contrast checked on white and black), and a secondary tint if needed.
3. Deliver as SVG (and PNG previews), with the grid and safe area shown.

**Avoid:** literal cables or plugs as the whole idea, padlocks as the main
shape (it isn't a security product first), Apple's logo or devices drawn in
detail, gradients that turn to mud at small sizes, and text in the icon.

---

## Stage 2: Screens (iPhone first, then iPad)

Using the chosen logo and accent colour, design the companion app's
screens. Follow iOS 26 conventions: Liquid Glass navigation and tab bars,
SF Symbols, system materials, large titles and native sheets. Keep the
wording below unless you have a clearly better plain-language version;
say so when you change it.

### Navigation today (improve it if you can, but explain why)

- **Unpaired:** one screen (welcome, then pairing).
- **Paired:**
  - The screen title is the Mac's name.
  - A **bottom tab bar** has one tab per dashboard page (by default
    **Activity** and **Controls**; users can add pages, so 1 to 10 tabs).
  - **Toolbar left:** the dashboards menu (switch, new, rename, duplicate,
    export, import, delete).
  - **Toolbar right**, as three separate groups:
    - [page menu + add widget] as icons;
    - [Edit / Done];
    - [⋯ More: Automations, Alerts, Settings].

### Screens and states to design

**Pairing (first run)**
1. **Welcome.** "Connect to your Mac". "On your Mac, open the MacBridge
   menu and choose Pair a Device. Then scan the code." **[Scan Code]**,
   then a "Paste pairing link" button.
   - When a Mac is on the USB cable, add a card: "*Studio Mac* is connected
     by cable". "Pair without a code. You'll confirm on the Mac."
     **[Pair over USB]**.
   - When Macs are seen nearby, show "Seen nearby: Studio Mac".
2. **Scanner.** A camera viewfinder: "Point at the code on your Mac."
   Include the case where the camera is unavailable, with a paste fallback.
3. **Pairing progress:**
   - "Connecting to Studio Mac…"
   - Then **Check the code**: "Does your Mac show the same code?", a big
     **482 913**, "Approve it on your Mac.", "Waiting… (1:48)", **[Cancel]**.
   - On approval, show "Paired with Studio Mac" briefly.
4. **Pairing problems.** One template with an icon, a message, **[Scan
   Again]** and **[OK]**. The messages:
   - "That isn't a MacBridge pairing code."
   - "This code has expired. Ask the Mac for a new one."
   - "The Mac didn't allow this device."
   - "Couldn't verify this Mac. Make sure you scanned the code on your own Mac's screen."
   - "Couldn't reach Studio Mac. Make sure this device is on the same network as the Mac."
   - "Lost the cable connection to Studio Mac. Check the cable, keep MacBridge open on both devices, and try again."
5. **Local Network denied.** A banner or screen: "MacBridge can't reach
   your Mac. Local Network access is off for MacBridge." **[Open Settings]**.

**Dashboard (the main experience)**

6. **Connected.** The Activity tab with widgets and a status chip
   "● Connected · Wi-Fi" or "● Connected · USB". The widgets:

   | Widget | What it shows |
   |---|---|
   | CPU | % ring, user/system split, area chart of the last minutes |
   | Memory | used % bar, used / compressed / swap, pressure badge (Normal, Warning, Critical) |
   | Network | down/up rates, line chart |
   | Disk | capacity bar, free space |
   | Battery | level, charging state, time remaining |

   The Controls tab:

   | Widget | What it shows |
   |---|---|
   | Media | now playing, play/pause, previous/next, volume slider, mute |
   | Music apps | which music apps are open |
   | Shortcuts | buttons that run the Mac's Shortcuts |
   | Running apps / Open apps | apps with a launch or quit action |

   The developer widgets:

   | Widget | What it shows |
   |---|---|
   | Builds running | Xcode builds in progress |
   | Test results | passed / failed counts and failing tests |
   | Simulators | booted, with boot and shut down actions |
   | Repositories | branch, changes, ahead/behind |

7. **Stale data.** Values dimmed, "Updated 25 s ago", status chip
   "◌ Reconnecting…".
8. **Edit mode.** Each widget shows move-earlier/later, resize (small →
   medium → large) and remove controls. **Add Widget** opens a sheet that
   lists the Mac's catalog (title + short description). Pages can be added,
   renamed and deleted. Also design an "Empty page" state ("Tap Edit,
   then Add Widget.") and a widget the Mac no longer offers ("needs
   attention" card).
   - Bonus: propose drag-to-reorder as an alternative to the move buttons.
   - Bonus: propose a widget options sheet (for example, choose which disk
     to show), built from the input building blocks above.
9. **Notices above the dashboard**, each with **[OK]**:
   - "This dashboard was changed on another device. The newer version is shown."
   - "Connect to the Mac to change dashboards."
   - "That file isn't a MacBridge dashboard."

**Mac states (shown over the dashboard, keeping the last values dimmed)**

10. The status chip plus a message card for each state:
    - "Studio Mac is asleep" / "MacBridge can't wake it; it reconnects
      when the Mac wakes."
    - "Studio Mac is being used by another account"
    - "Sharing is paused on Studio Mac"
    - "Can't reach Studio Mac" / "Is it on and on the same network? If it
      moved to a new network, choose Share on This Network in its menu
      bar." **[Try Again]**
    - "Update needed": "Update this app" or "Update MacBridge on your Mac",
      with both version numbers.
11. **Identity changed.** Full screen; the most serious state. "Studio Mac's
    identity has changed". "This happens after MacBridge is reinstalled or
    moved to a new Mac. It can also mean another computer is pretending
    to be your Mac." "To keep using it, pair again from the Mac."
    **[Pair Again]**, **[Remove This Mac]** (destructive). There is no
    "connect anyway". It should be clear without being alarming.
12. **Removed by the Mac.** "Studio Mac removed this device". "To connect
    again, pair from the Mac." **[Pair Again]** **[OK]**.

**Actions and secondary screens**

13. **Confirm a high-impact action.** A sheet: "Quit "Xcode" on Studio
    Mac?" "This happens on Studio Mac. Unsaved work in the app may be
    lost." **[Confirm]** (red, then Face ID) **[Cancel]**.
14. **Action result.** Inline status on a widget after a tap (sending → done
    / failed with reason), and an error line under the dashboard.
15. **Automations.** A list of automations with an enable toggle, last run
    and result. Run-now buttons for manual ones. Run history with failure
    reasons.
16. **Alerts.** A list of alerts from the Mac (title, time, read/unread).
17. **Settings.**
    - Mac: name, version, **Forget This Mac** (destructive, confirmed).
    - This device: app version, key storage ("Secure Enclave"), build
      expiry date.
    - Prepare/Share Diagnostics.
18. **Build expiry banner.** "This build stops working in 5 days. Reinstall
    it from your Mac (scripts/install-ios.sh) to renew." It should be
    noticeable without dominating the dashboard; also design the expired
    state.

**iPad**

19. The dashboard with the 4-column grid, a sidebar or top tabs for pages
    (iPadOS 18+ tab bar that can become a sidebar), and keyboard shortcuts
    shown in menus (⌘E Edit, ⌘[ / ⌘] previous/next page).
20. Landscape and Stage Manager window sizes.

### Deliverables for Stage 2

- **A small design system first:**
  - colours: accent, threshold normal/warning/critical, stale/dimmed;
  - type scale using Dynamic Type text styles;
  - widget card anatomy (title, primary value, secondary rows, chart,
    controls) at small, medium and large sizes;
  - the status chip in each state;
  - spacing and corner radii;
  - light and dark mode.
- **Then each screen above** for iPhone (6.3" portrait), in light mode,
  plus dark mode for the dashboard and the identity-changed screen, and
  the largest accessibility text size for the dashboard and welcome.
- **iPad** for screens 6, 8 and 19.
- **Notes per screen:** which SF Symbols, which system components
  (`TabView`, `NavigationStack`, `.sheet`, `ContentUnavailableView`,
  `Menu`, `ToolbarItemGroup`), and any wording changes with reasons.
- **Prioritise:** welcome and pairing (1–4), connected dashboard (6),
  edit mode (8), identity changed (11), then the rest.
