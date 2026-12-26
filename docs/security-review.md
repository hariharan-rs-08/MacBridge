# Security review checklist (release)

Tick each item for every release; link the evidence.

## Identity and pairing
- [ ] Mac key in the Secure Enclave or data-protection Keychain, this device only (self-check `keyStorage`)
- [ ] Hardware change renews the identity and clears devices (AgentHost tests)
- [ ] Pairing: one-time code, 5 minutes, 10 wrong attempts, comparison code on both screens, approval on the Mac (PairingCoordinator tests, end to end)
- [ ] Pairing over USB: no comparison code; the "over USB" flag is set only for claims arriving on the loopback listener, never from the device's message; the Mac prompt shows "Connected by cable" (ADR-016, PairingCoordinator tests)
- [ ] Pairing links refuse public addresses, host names and leading zeros (BridgeSecurity tests)

## Transport
- [ ] TLS 1.3 only, mutual, SPKI pins both ways; key mismatch → IdentityChanged (end to end)
- [ ] Pre-auth: 4 KiB frames, 10 s deadline, 4 connections per address / 16 total, 5 claims per minute (limits tests)
- [ ] Frames nested deeper than 32 refused before decoding
- [ ] Network listener only on trusted networks, bound to the interface; loopback listener for USB only
- [ ] USB pipes: HMAC with usbLinkKey, single-use splice by source port (ADR-016 review)

## Authorization
- [ ] Every command needs a permission, except the reviewed list (SafetyTests)
- [ ] No shell-like operation exists (SafetyTests)
- [ ] Locked-screen policy per permission; quit needs on-device confirmation
- [ ] Automations: owner's current grant + unattended grant; revoke disables (automation tests)
- [ ] Webhooks: loopback, HMAC, 5-minute window, replay cache, size and rate limits

## Commands and tools
- [ ] Apps and Shortcuts only from the Mac user's lists
- [ ] External tools: absolute paths, fixed arguments, no shell, timeout, output cap
- [ ] Hostile git repositories refused before git runs (DeveloperTests)
- [ ] Now Playing: `/usr/bin/perl` runs only the bundled `now-playing.pl` with the bundled `NowPlayingBridge.dylib` (both signed in the app), with no input from a device; the app never loads the library (ADR-017)

## Storage and privacy
- [ ] Signed stores refuse edited files; quarantined, never overwritten
- [ ] Diagnostics redacted (Redactor tests)
- [ ] Audit log: no payloads, rotated, 30 days
- [ ] Exports (dashboards) carry no keys or addresses

## Distribution
- [ ] Developer ID signature, hardened runtime, notarized and stapled (`scripts/release-mac.sh`)
- [ ] Public repository scanned for team IDs, personal paths and secrets before each push
