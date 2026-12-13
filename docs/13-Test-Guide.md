# 13. End-of-project test guide

The build runs to the end without review stops; this guide collects
everything that automated tests can't cover (real devices, macOS
permission prompts, a cable, a second Mac). Each phase adds a section.

## How to report a bug

1. Note what you did, what you expected and what happened.
2. Export diagnostics from both apps (Mac: menu > Diagnostics; iPhone:
   Settings > Diagnostics), once diagnostics export exists (Phase 1).
   Exports contain no keys, codes or full addresses.
3. Open an issue in the repository with both files attached.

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
