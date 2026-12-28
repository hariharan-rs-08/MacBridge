# MacBridge privacy notes

MacBridge connects your iPhone or iPad to your own Mac on your own network
(or a USB cable). There is no MacBridge server and no account.

## What leaves the Mac

- Only to devices you paired: activity readings, the state of controls you
  allowed, dashboards, automations and alerts.
- Nothing to the internet. Optional webhooks listen on this Mac only
  (127.0.0.1) and are off by default.
- The Mac app never checks for updates or contacts an update server.

## What is stored, and where

| Data | Where | Protection |
|---|---|---|
| The Mac's key | Keychain (Secure Enclave where available), this device only | Not exportable; not in backups |
| Each iPhone's key | iPhone Keychain (Secure Enclave when it works for TLS), this device only | Not exportable |
| Paired devices, grants | `~/Library/Application Support/MacBridge/devices.json` | Signed; an edited file is refused |
| Trusted networks | `networks.json` | Salted router fingerprints only; no Wi-Fi names, no location |
| Dashboards, automations, settings | `…/MacBridge/*.json` | Signed, file mode 0600 |
| Webhook secrets | Mac Keychain | Shown once |
| Audit log | `…/MacBridge/Audit/` | Who did what, outcome; no command contents; 30 days |
| Offline copy of dashboards | iPhone app container | No keys or addresses |
| Claude Code status (Claude widget, only after **Connect**) | `…/MacBridge/ClaudeCode/sessions/` (one file per session, newest only) | What Claude Code gives its status line: model, project folder, cost estimate, context use, plan usage limits. Deleted after 8 days or on **Disconnect**; sent only to paired devices with "See activity" |
| Antigravity quota (Antigravity widget) | In memory only | Read with Google's `agy usage --json`; agy keeps its own sign-in in the Keychain, which MacBridge never reads. `…/MacBridge/Antigravity/` holds agy's working folder and the Terminal scripts for installing and signing in |
| Running servers (Running Servers widget) | In memory only | Program name, ports, folder name and age of your own listening processes are sent to devices with "See developer status". Command lines are read on the Mac only, to restart a server; the restart script (`…/MacBridge/Servers/`, deleted after an hour) holds the command and its folder |
| Bluetooth devices (Bluetooth widget) | In memory only | Names, kinds, connection state, battery and Bluetooth addresses of paired devices are sent to devices with "See activity" |

## Diagnostics

Exports are made only when you ask (Mac menu, iPhone Settings). They hold
versions, states and MacBridge's own log, with pairing links removed, keys
shortened and addresses cut to their last part. You decide where to send them.

## Permissions MacBridge asks for

| Permission | Why | Without it |
|---|---|---|
| Local Network (both) | To find and reach your Mac | Pair by link, or use USB |
| Camera (iPhone) | To scan the pairing code | Paste the link instead |
| Face ID (iPhone) | To confirm actions such as quitting an app | The passcode is used |
| Accessibility (Mac) | Media keys | Media keys are disabled |
| Automation (Mac, per app) | Music and Spotify controls | Those controls are disabled |
| Files and Folders (Mac) | Repositories and test results you choose | That folder isn't read |
| Notifications (both) | Alerts | Alerts stay in the in-app list |
