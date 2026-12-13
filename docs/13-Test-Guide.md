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
