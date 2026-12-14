# MacBridge privacy notes

MacBridge connects your iPhone or iPad to your own Mac on your own network
(or a USB cable). There is no MacBridge server and no account.

## What leaves the Mac

- Only to devices you paired: activity readings, the state of controls you
  allowed, dashboards, automations and alerts.
- Nothing to the internet. Optional webhooks listen on this Mac only
  (127.0.0.1) and are off by default.
- Mac updates (when signed builds exist) check one appcast address over
  HTTPS; development builds never check.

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
