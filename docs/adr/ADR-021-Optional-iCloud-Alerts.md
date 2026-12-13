# ADR-021: Optional Alerts Through the User's iCloud

- **Status:** Proposed (depends on the CloudKit spike and the iOS distribution channel)
- **Date:** 2026-12-10
- **Refines:** FR-11

## Context

Users want alerts such as "Build finished" on their phone while the app
is in the background. iOS suspends the app, and the local connection
with it. Push notifications through APNs need a server, and the product
has no cloud service (ADR-010).

## Options considered

1. **Alerts on the Mac only, history in the app.** Always works; misses the main scenario.
2. **Local notifications on iOS while the app runs.** Only while in the foreground or briefly after.
3. **Own push relay server.** Breaks local-first; needs operations and accounts.
4. **CloudKit subscription in the user's own private iCloud database.** The Mac writes a small record; iOS gets a notification from Apple. No MacBridge server.

## Decision (proposed)

- Phase 6a: options 1 and 2. Always available.
- Phase 6b: option 4, **opt-in, off by default**, after a spike shows:
  - CloudKit works for the Developer ID Mac app and the chosen iOS signing method, with one shared container;
  - delivery time is acceptable (target p95 under 30 s).
- The record holds only a title and an event ID ("Build finished"). Details load over the local session when the user opens the app.
- Records are deleted after delivery or after 24 hours.

## Consequences

- No MacBridge server; alerts depend on the user's iCloud account being signed in on both devices.
- If iCloud is off, behaviour falls back to Phase 6a.

## Security and privacy

- Data goes to the user's own private iCloud database, not to us.
- Only titles chosen by the user's notification settings leave the Mac; no command output, paths or metrics values.
- The feature is shown in onboarding as the only part of MacBridge that uses the internet.
