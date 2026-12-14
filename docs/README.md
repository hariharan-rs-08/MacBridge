# MacBridge architecture documents

Start with the [project README](../README.md) for the summary of
decisions. These documents are the detailed baseline.

| #  | Document                                              | Covers                                                           |
|----|-------------------------------------------------------|------------------------------------------------------------------|
| 1  | [Product concept](01-Product-Concept.md)              | Vision, personas, modules, principles, success measures         |
| 2  | [Requirements](02-Requirements.md)                    | Functional and non-functional requirements, traceability        |
| 3  | [High-level design](03-High-Level-Design.md)          | Components, packages and who uses them, deployment              |
| 4  | [Low-level design](04-Low-Level-Design.md)            | Envelope, operations, state machine, pipelines, concurrency     |
| 5  | [Data flow](05-Data-Flow.md)                          | Discovery, pairing, metrics, commands, recovery, automation     |
| 6  | [Security architecture](06-Security-Architecture.md)  | Threat model, trust boundaries, authorization, automation, webhooks |
| 7  | [Connectivity and USB](07-Connectivity-and-USB.md)    | Wi-Fi, USB over usbmuxd, transport selection, failover          |
| 8  | [Roadmap](08-Implementation-Roadmap.md)               | Phases, exit criteria, MVP                                      |
| 9  | [Testing and quality](09-Testing-and-Quality.md)      | Test pyramid, fakes, performance and security tests             |
| 10 | [Risks and decisions](10-Risks-and-Decision-Log.md)   | Risk register, ADR index, open decisions                        |
| 11 | [Reference: PhoneBox](11-Reference-PhoneBox.md)       | What we adopt, adapt and avoid from a comparable project        |
| 12 | [Phase 0 review](12-Phase-0-Review.md)                | Exit criteria, spike results, design changes, carried items     |
| 13 | [Test guide](13-Test-Guide.md)                        | What to check on real devices at the end, and how to report bugs |
| 14 | [Phase 1 review](14-Phase-1-Review.md)                | Exit criteria, what was built, findings, carried items          |
| –  | [User guide](user-guide.md)                           | Setting up and using MacBridge                                   |
| –  | [Privacy notes](privacy.md)                           | What is stored, where, and what leaves the Mac                   |
| –  | [Security review checklist](security-review.md)       | What to verify for every release                                 |
| –  | [UX flows (Phase 0 draft)](ux/phase-0-flows.md)       | Screens and wording for pairing, status and permissions         |

## Architecture decision records

| ADR | Title | Status |
|-----|-------|--------|
| [ADR-013](adr/ADR-013-Pairing-and-Device-Identity.md) | Pairing and device identity | Accepted |
| [ADR-014](adr/ADR-014-Wire-Protocol.md) | Wire framing and serialization | Accepted |
| [ADR-015](adr/ADR-015-Mac-App-Structure-and-Distribution.md) | Mac app structure, distribution and OS baseline | Accepted |
| [ADR-016](adr/ADR-016-USB-Transport-via-usbmuxd.md) | USB transport via usbmuxd | Accepted, Developer ID builds only |
| [ADR-017](adr/ADR-017-Media-Control.md) | Media control strategy | Accepted |
| [ADR-018](adr/ADR-018-Undocumented-Interfaces.md) | Policy for undocumented interfaces | Accepted |
| [ADR-019](adr/ADR-019-Trusted-Networks.md) | Trusted networks | Accepted (fingerprint spike in Phase 0) |
| [ADR-020](adr/ADR-020-Agent-Driven-Companion.md) | Agent-driven companion | Accepted |
| [ADR-021](adr/ADR-021-Optional-iCloud-Alerts.md) | Optional alerts through the user's iCloud | Proposed |

ADR-001 to ADR-012 are short decisions recorded in the table in
[document 10](10-Risks-and-Decision-Log.md#102-decision-log).
