# MacBridge user guide

## Set up

1. **Mac:** open MacBridge (menu bar). In the welcome window choose
   **Pair a Device**. macOS asks about the local network: **Allow**.
2. **iPhone or iPad:** open MacBridge, tap **Scan Code**, point the camera
   at the Mac's code (or use **Copy Pairing Link** on the Mac and **Paste**).
3. Check that both screens show **the same 6-digit code**, then click
   **Allow** on the Mac. Pairing also trusts the network the Mac is on.

**With a cable instead of a code:**
1. Connect the iPhone or iPad to the Mac, unlock it, and tap **Trust** if
   asked.
2. Open MacBridge on both devices. The iPhone shows "*Mac name* is connected
   by cable": tap **Pair over USB**.
3. The iPhone says "Confirm on your Mac". Click **Allow** on the Mac: no
   code is needed over the cable.

A device paired by cable connects over USB at once. Wi-Fi works when the
Mac is on a trusted network; pair once with a code, or trust the network in
Settings.

## Everyday use

- The dashboard shows the Mac's activity and controls. Tap **Edit**:
  - **+** adds a widget, the red **−** removes one;
  - drag the corner handle to resize, hold and drag a card to move it;
  - tap a card to change its options (for example which disk to show);
  - the page menu renames, adds, moves and deletes pages.
  Every device paired with the Mac sees the same dashboards. Switch or
  create dashboards from the menu at the top left. On iPad: ⌘E edit,
  ⌘[ / ⌘] pages.
- The status chip says how you're connected (Wi-Fi or USB). With a cable
  attached and the app open, MacBridge uses USB.
- **Menu (•••) › Settings › Appearance:** System Default, Light or Dark,
  and an app colour (MacBridge, Black, Blue, Orange, Purple, Pink). They
  change buttons, charts and controls on this device only; warnings and
  delete buttons keep their own colours.
- **Menu (•••) › Automations / Alerts** on the iPhone; **Automations…** on
  the Mac to create them.

## What a device may do

Mac menu › **Devices…**: each device starts with "See activity". Turn on
more per device: Launch apps, Media control, Run Shortcuts, Quit apps
(asks for Face ID on the device), developer status, simulators. A device
can also ask; the Mac shows Allow / Deny. **Remove…** disconnects it at once.

Mac menu › **Settings…**:

- **Networks:** where MacBridge listens. On other networks it is invisible
  (USB still works). Rename or remove networks here.
- **Controls:** which apps devices may open, which Shortcuts they may run,
  what works while the Mac is locked.
- **Developer:** test results, simulators, repositories (off by default).

## When something's wrong

| You see | Do this |
|---|---|
| "Sharing paused on this network" | Choose **Share on This Network** in the Mac's menu, if it's your network |
| "Can't reach …" | Is the Mac awake and on the same network? |
| "… identity has changed" | Pair again from the Mac. If you didn't reinstall MacBridge, check which computer you're connecting to |
| "Removed by the Mac" | Pair again from the Mac |
| "Update this app" / "Update MacBridge on your Mac" | Install the newer version on the side named |
| "This build stops working in N days" | Reinstall from the Mac: `scripts/install-ios.sh` |

Reporting a bug: [test guide](13-Test-Guide.md#how-to-report-a-bug).
