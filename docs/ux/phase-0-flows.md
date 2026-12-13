# Phase 0 UX flows (for review)

Low-fidelity screens for the first release: what each screen says and
when it appears. Layout and visual design come later; **the wording and
the flow are what to review here.** Each screen names the connection
state ([4.6](../04-Low-Level-Design.md#46-connection-state-machine-companion)) or
error code ([4.12](../04-Low-Level-Design.md#412-error-model)) that shows it, so
the app and the state machine stay in step.

Review questions are marked **▸ Decide**.

---

## Mac

### M1. First launch

```text
┌───────────────────────────────────────────────────────┐
│  Welcome to MacBridge                                  │
│                                                        │
│  See and control this Mac from your iPhone or iPad,    │
│  on your own network. Nothing goes through the         │
│  internet or a MacBridge server.                       │
│                                                        │
│  [✓] Open MacBridge when I log in                      │
│                                                        │
│  Next you'll pair a device. macOS will ask whether     │
│  MacBridge may use the local network: choose Allow.    │
│                                                        │
│                           [ Not now ]  [ Pair a device ]│
└───────────────────────────────────────────────────────┘
```

- "Open at login" uses `SMAppService.mainApp` (ADR-015); on by default, changeable later.
- The Local Network prompt appears when sharing first starts; the text above prepares the user for it.
- ▸ Decide: start sharing immediately after onboarding, or only after the first pairing?

### M2. Menu-bar menu

```text
 ⌁ MacBridge                         ⌁ MacBridge
 ──────────────────────────          ──────────────────────────
 ● Sharing on "Home Wi-Fi"           ○ Sharing paused on this network
   2 devices connected                 MacBridge isn't visible here.
 ──────────────────────────           [ Share on this network ]
 Pair a device…                      ──────────────────────────
 Devices…                            Pair a device…
 Pause sharing                       Devices…
 ──────────────────────────          ──────────────────────────
 Settings…                           Settings…
 Quit MacBridge                      Quit MacBridge
```

- Left: a trusted network ([ADR-019](../adr/ADR-019-Trusted-Networks.md)); the label is the user's name for the network, never its Wi-Fi name read with Location permission.
- Right: an untrusted network. No pop-up; the icon changes to the hollow dot.
- **Pause sharing** sends `goodbye(paused)` to every device; the item becomes **Resume sharing**.
- If another macOS account is at the screen, this account's menu shows "Paused while another user is using this Mac" (4.17).

### M3. Pairing window

```text
┌─────────────────────────────────────────┐
│  Pair a device                     4:52 │
│                                         │
│        ██▀▀▀▀▀██  ▄▄ ██▀▀▀▀▀██         │
│        ██ ███ ██ ▀█▄ ██ ███ ██         │
│        ██▄▄▄▄▄██ █ ▄ ██▄▄▄▄▄██         │
│        (QR code)                         │
│                                         │
│  1. Open MacBridge on your iPhone or    │
│     iPad and tap Scan.                  │
│  2. Check that both screens show the    │
│     same 6-digit code.                  │
│                                         │
│  This code works once and expires in    │
│  5 minutes.                [ Cancel ]   │
└─────────────────────────────────────────┘
```

- The QR carries the pairing link ([ADR-013](../adr/ADR-013-Pairing-and-Device-Identity.md)); pairing trusts the current network.
- After 5 minutes or 10 wrong attempts: "This code has expired. [ New code ]".
- No text link is shown by default (copying it to the phone is a way to leak it); ▸ Decide: offer "Show link" for devices without a camera?

### M4. Approve a device

```text
┌─────────────────────────────────────────┐
│  Allow "Hari's iPhone" to connect?      │
│  iPhone 17 Pro Max · iOS                │
│                                         │
│  Check this code matches your iPhone:   │
│                                         │
│              482 913                    │
│                                         │
│  It will be able to see this Mac's      │
│  activity. You can give it more         │
│  permissions later.                     │
│                                         │
│      [ Codes don't match ]  [ Allow ]   │
└─────────────────────────────────────────┘
```

- Appears when a valid `pair.claim` arrives; closes after 2 minutes ("pair.code_expired" to the phone).
- "Codes don't match" rejects (`pair.rejected`) and offers "Start again".
- The device's name comes from the phone and is shown in quotes; it is never trusted as identity.

### M5. Devices

```text
┌─────────────────────────────────────────────────────────┐
│  Devices                                                 │
│  ┌───────────────────────────────────────────────────┐  │
│  │ Hari's iPhone        Connected · Wi-Fi             │  │
│  │ iPhone 17 Pro Max    Paired 13 Dec                 │  │
│  │   [✓] See activity   [ ] Launch apps               │  │
│  │   [ ] Media control  [ ] Run Shortcuts             │  │
│  │   [ ] Quit apps (asks on the phone)                │  │
│  │                         [ Rename ]  [ Remove… ]   │  │
│  └───────────────────────────────────────────────────┘  │
│  Hari's iPad          Last seen 2 hours ago        ›     │
└─────────────────────────────────────────────────────────┘
```

- Permissions are the 2.4 groups, in plain words. "Remove…" revokes: the device is disconnected at once (`goodbye(revoked)`).
- A permission request from a phone (`grants.request`) shows a notification: "Hari's iPhone asks for Media control. [ Deny ] [ Allow ]".

### M6. macOS permissions (shown only when a feature needs one)

```text
┌─────────────────────────────────────────┐
│  Play and pause needs Accessibility      │
│                                          │
│  MacBridge sends the play/pause key the  │
│  same way your keyboard does. macOS asks │
│  you to allow this once.                 │
│                                          │
│  [ Not now ]   [ Open System Settings ]  │
└─────────────────────────────────────────┘
```

- Same pattern for Automation (per app), and Files and Folders (Phase 5).
- Until granted, the capability reports `osPermissionRequired` and the phone shows "Needs permission on your Mac".

### M7. Trusted networks (Settings)

```text
 Networks where MacBridge is shared
   Home Wi-Fi           added when you paired "Hari's iPhone"   [ Remove ]
   Office Ethernet      added 13 Dec                            [ Remove ]
 [ ] Share on every network (not recommended)
```

---

## iPhone and iPad

### I1. First launch

```text
┌───────────────────────────┐
│                           │
│   Connect to your Mac     │
│                           │
│   On your Mac, open the   │
│   MacBridge menu and      │
│   choose Pair a device.   │
│   Then scan the code.     │
│                           │
│   MacBridge will ask to   │
│   find devices on your    │
│   local network.          │
│                           │
│      [ Scan code ]        │
└───────────────────────────┘
```

- State `Discovering`. The camera prompt appears on **Scan code**; the Local Network prompt when the first connection starts.

### I2. Local Network denied (`discovery.local_network_denied`)

```text
   MacBridge can't reach your Mac

   Local Network access is off for MacBridge.
   Settings › Privacy & Security › Local Network
   › MacBridge

          [ Open Settings ]
```

- No silent retries; checked again when the app returns to the foreground.

### I3. Pairing

```text
 Scanning…            Connecting to            Check the code
                      "Studio Mac"…
 ┌─────────────┐                               Does your Mac show
 │  camera     │      (spinner)                the same code?
 │  viewfinder │
 └─────────────┘                                  482 913
 Point at the code                             Approve it on your Mac.
 on your Mac.                                  Waiting… (1:48)
                                                     [ Cancel ]
```

- States: `Claiming` → `AwaitingApproval(comparisonCode)` → `Connecting`.
- On approval: "Paired with Studio Mac" for a moment, then the dashboard.

### I4. Pairing problems

| Situation | Code | Message | Action |
|---|---|---|---|
| Not a MacBridge code | – | "That isn't a MacBridge pairing code." | Scan again |
| Code expired or used | `pair.code_expired`, `pair.code_invalid` | "This code has expired. Ask the Mac for a new one." | Scan again |
| Rejected on the Mac | `pair.rejected` | "The Mac didn't allow this device." | Scan again |
| Wrong Mac answered | `pair.key_mismatch` | "Couldn't verify this Mac. Make sure you scanned the code on your own Mac's screen." | Scan again |
| Address not allowed | (link refused) | "This code points outside your local network and can't be used." | – |

### I5. Dashboard status

```text
 Studio Mac  ● Connected · Wi-Fi          Studio Mac  ◌ Reconnecting…
 ┌──────────┐ ┌──────────┐               ┌──────────┐ ┌──────────┐
 │ CPU  43% │ │ Memory   │               │ CPU  43% │ │ Memory   │   values dimmed,
 │  (gauge) │ │  10.7 GB │               │  (gauge) │ │  10.7 GB │   "Updated 25 s ago"
 └──────────┘ └──────────┘               └──────────┘ └──────────┘
```

- Status chip by state: `Connected` "Connected · Wi-Fi/USB"; `Reconnecting` "Reconnecting…"; `Suspended` nothing (app is in the background).
- Values older than 3 sampling intervals are dimmed with "Updated N s ago" (4.11).

### I6. Mac unavailable (`MacUnavailable`, `Failed`)

| State | Message | Secondary |
|---|---|---|
| `MacUnavailable(sleeping)` | "Studio Mac is asleep" | "It reconnects when the Mac wakes." |
| `MacUnavailable(userSwitched)` | "Studio Mac is being used by another account" | – |
| `MacUnavailable(paused)` | "Sharing is paused on Studio Mac" | – |
| `Failed(unreachable)` | "Can't reach Studio Mac" | "Is it on and on the same network? If it moved to a new network, choose Share on this network in its menu bar." **[ Try again ]** |
| `Failed(versionUnsupported)` | "Update needed" | "Update MacBridge on your Mac" or "Update this app", with both versions |

### I7. Identity changed (`IdentityChanged`, `conn.identity_changed`)

```text
┌───────────────────────────┐
│          ⚠︎               │
│  Studio Mac's identity    │
│  has changed              │
│                           │
│  This happens after       │
│  MacBridge is reinstalled │
│  or moved to a new Mac.   │
│  It can also mean another │
│  computer is pretending   │
│  to be your Mac.          │
│                           │
│  To keep using it, pair   │
│  again from the Mac.      │
│                           │
│     [ Pair again ]        │
│   [ Remove this Mac ]     │
└───────────────────────────┘
```

- Full screen; there is no "connect anyway". Never accepts a new key automatically (6.10).

### I8. Removed by the Mac (`Unpaired`)

```text
   Studio Mac removed this device

   To connect again, pair from the Mac.
        [ Pair again ]   [ OK ]
```

### I9. Confirming a high-impact action (Phase 3)

```text
 ┌───────────────────────────┐
 │ Quit "Xcode" on Studio Mac?│
 │ Unsaved changes may be lost│
 │                            │
 │  [ Cancel ]  [ Quit ]      │   → Face ID / passcode
 └───────────────────────────┘
```

- Native sheet; shown when the capability has `requiresConfirmation` (ADR-020). A widget definition can't change or skip it.

---

## Open questions for the review

1. **M1:** start sharing right after onboarding, or only after the first pairing?
2. **M3:** offer a "Show link" fallback for devices without a camera?
3. **M5:** are the plain-language permission names right ("See activity", "Launch apps", "Media control", "Run Shortcuts", "Quit apps")?
4. **I6:** should "Mac asleep" offer anything (for example a reminder that remote wake isn't supported)?
5. **I7:** is the identity warning clear enough without being alarming?
