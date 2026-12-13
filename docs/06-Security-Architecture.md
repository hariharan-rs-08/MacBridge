# 6. Security Architecture

## 6.1 Security objectives

- Only explicitly paired devices can establish an authenticated session.
- Each device has its own identity; no secret is shared between devices.
- Every command is authorized independently of pairing.
- All communication is encrypted and integrity-protected, on Wi-Fi and USB alike.
- Credentials are protected at rest and never leave the device that created them.
- Revocation takes effect immediately, including for open sessions and automations.
- The agent runs with the minimum privileges required.
- Sensitive information is excluded from logs and notifications by default.

## 6.2 Threat model

Assets:

- Agent and device private keys.
- Mac system and process information.
- Ability to launch applications or run approved controls.
- Automation definitions and webhook secrets.
- Dashboard configuration and user preferences.

Threats and the control for each:

| Threat | Control |
|---|---|
| Rogue client on the local network | Mutual TLS; pre-auth sessions limited to `pair.claim` (only while a code is on screen) and `session.hello`, 4 KiB frames, rate limits |
| Strangers on a café, hotel or guest network | No listener and no Bonjour on networks the user has not trusted (ADR-019) |
| Spoofed Bonjour advertisement | Discovery is a hint; the agent key is pinned from the QR code |
| Man-in-the-middle during pairing | Agent key pinned from the QR; comparison code from both keys confirmed on the Mac |
| Someone else's QR code (wrong Mac) | Agent name and comparison code shown on both screens; Mac-side approval required |
| Guessing or reusing a pairing code | 128-bit code, single use, 5-minute life, dropped after 10 wrong attempts |
| Stolen or lost companion | Revoke on the Mac; key is "this device only", so a backup restore does not carry it |
| Replay of an earlier command | TLS 1.3 prevents replay on the wire; `idem` cache prevents double execution after reconnect |
| Malformed or oversized payload | Framer size limits, strict decoding, fuzz tests |
| Unauthorized capability call | Per-device grants checked on every request |
| Automation used to escalate | Runs as its owner with current grants plus unattended grants (6.8) |
| Other app on the iPhone abusing the USB loopback port | TLS pinning makes the pipe useless to it; nonce handshake keeps it out of the pipe pool (ADR-016) |
| Webhook endpoint abuse | Off by default, per-webhook secret, signed requests, can only trigger named automations (6.9) |
| Compromised third-party integration | Integrations get only their own settings; tokens stay on the Mac |
| Exposure through logs or notifications | `os.Logger` privacy annotations; notification bodies generic by default |
| Undocumented API breaking or misbehaving after an OS update | Isolated, optional adapters (ADR-018) |
| Hostile repository config making `git` run a program | Settings that run programs forced off; read-only subcommands (6.7) |
| Migrated or cloned Mac reusing the agent identity | "This device only" agent key plus hardware binding (6.10) |
| Malware running as the Mac user | Out of scope: it already has the user's rights. Safeguard: the device registry is signed with a Keychain key, so an edited file is rejected (6.10) |
| Misleading UI sent to the companion | Definitions are data only; no free-text or secure input; native confirmation (6.15) |

## 6.3 Trust boundaries

1. Discovery is untrusted.
2. Pairing is the trust-establishment boundary, and needs a person at the Mac.
3. The mutual TLS session is the authenticated transport boundary.
4. Authorization is checked at the operation boundary, for devices and automations alike.
5. Each macOS adapter is a controlled interface to host functionality.
6. Each listener (bridge, webhook) serves exactly one API surface and has its own policy.
7. Third-party integrations receive only the data and permissions they need.

## 6.4 Pairing and identity

Specified in [ADR-013](adr/ADR-013-Pairing-and-Device-Identity.md). Summary:

- The agent has a long-lived P-256 identity key in the Mac's Keychain and a self-signed certificate. The pin is the SHA-256 of the key's SubjectPublicKeyInfo (SPKI), so the certificate can be renewed without re-pairing.
- The QR code contains the agent name, addresses, port, SPKI fingerprint and a one-time code. It never contains a long-lived secret.
- The companion generates its own P-256 key and self-signed certificate, and presents it in the TLS handshake of the pairing claim, so the claim proves it holds the key.
- Both screens show a 6-digit comparison code derived from both public keys and the code. The Mac user approves only if they match.
- Later sessions use mutual TLS: the companion pins the agent SPKI, the agent identifies the device by the SPKI of its certificate in the device registry.
- There are no bearer tokens, so there is nothing that can be copied and replayed from another device.

## 6.5 Transport security

- TLS 1.3 only, through Network.framework (`sec_protocol_options`).
- The companion's verify block accepts the server only if the leaf certificate's SPKI hash equals the pin. There is no fallback to the system trust store and no host-name check override that accepts anything else.
- The agent requests a client certificate. Unknown or revoked certificates are allowed to finish the TLS handshake only so the session layer can answer `auth.device_unknown` or `auth.device_revoked` clearly; such a session can do nothing else and is closed.
- Never disable certificate checks to make local networking work, including in debug builds.
- IP address, host name and Bonjour service name are routing hints, not identity.
- The same TLS session runs over the USB pipe; the cable adds no trust.

## 6.6 Authorization

Capability-based access control with the permissions in
[2.4](02-Requirements.md#24-permissions-and-authorization).

Every check includes:

- The principal (device, automation or local user).
- The device's current status (active, not revoked).
- The permission grant for the operation.
- Operation-specific validation.
- Rate limits and confirmation policy.
- The locked-screen policy and the active-user check (4.17).

Pairing grants only `system.metrics.read`. Pairing never implies
unrestricted access.

A companion can ask for a permission with `grants.request`. The Mac
shows a notification naming the device and the permission, with Approve
and Deny; nothing changes until the Mac user answers. Requests expire
after 10 minutes, and a device can have at most 3 pending.

## 6.7 Command safety

- No general-purpose shell endpoint.
- No AppleScript, JXA or shell text from a client. The agent only runs fixed scripts it ships with, with typed, escaped parameters.
- Allowlisted operations with typed parameters; bundle IDs and Shortcut names validated against what the Mac user chose.
- External tools (`shortcuts`, `xcrun`, `git`) run with absolute paths, fixed argument lists, no shell, a timeout and an output size cap.
- A repository's own config can make `git` run programs (for example `core.fsmonitor`). So `git` runs only read-only subcommands (`status`, `log`, `rev-parse`, `branch`), with `--no-optional-locks`, `-c core.fsmonitor=false`, `-c core.hooksPath=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`, and an environment reduced to `PATH` and `HOME`. A test runs it against a repository with a hostile config.
- Shortcuts are High sensitivity, because a Shortcut can run shell scripts. Only Shortcuts the Mac user listed can run, and the companion can't pass free text into them.
- Operations whose descriptor has `requiresConfirmation` (`processes.quit`) need confirmation in the companion's native sheet with Face ID or the device passcode (`LocalAuthentication`). Confirmation on the Mac is an optional setting, useful when the Mac user wants to see every quit.
- Security-relevant outcomes go to the audit log without secrets.

## 6.8 Automation authorization

- Every automation has an `owner`: a device ID or `localUser`.
- At run time each step is authorized as `Principal.automation(id, owner)`, which requires:
  - the owner's **current** grant for the step's permission, and
  - the owner's `automation.unattended.<permission>` grant, because no person is there to see it.
- Revoking a device disables every automation it owns, and records that in the audit log.
- `localUser` automations are created in the Mac app only.
- Automations have a step limit (20), a total time limit (5 minutes) and cannot start other automations, so they can't loop.

## 6.9 Webhook listener

- Off by default. When on, it listens on its own port, separate from the bridge listener, and serves only `POST /hooks/<hook-id>`.
- Binds to `127.0.0.1` by default; LAN binding is an explicit extra setting.
- Each webhook has its own 256-bit secret, created on the Mac and shown once.
- Requests must carry `X-MacBridge-Timestamp` and `X-MacBridge-Signature: HMAC-SHA256(secret, timestamp + "." + body)`. Timestamps older than 5 minutes are refused; signatures seen in that window are refused (replay cache).
- Body limit 64 KiB; rate limit 30 requests per minute per hook.
- A webhook can only trigger the automation it was created for. Webhooks are created in the Mac app, so that automation's owner is `localUser`, and it follows the rules in 6.8.
- Plain HTTP is accepted only on `127.0.0.1`. A LAN-bound listener uses TLS with the agent certificate.

## 6.10 Storage

Companion:

- Device private key, device certificate and agent pins in the Keychain, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`. Each paired Mac is one generic-password item (`KeychainPairedMacStore`). The device key is a Secure Enclave key when a loopback mutual-TLS self-test shows TLS client authentication can sign with it, otherwise a software key (`DeviceIdentityProvider`, `TLSSelfTest`).
- Dashboard configuration in the app container.
- No secrets in `UserDefaults`, logs, crash reports or exported dashboard files.
- On `conn.identity_changed` the companion shows a full-screen warning and offers only pairing again. It never replaces a pin automatically.

Mac:

- Agent private key in the data-protection Keychain with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, not exportable, so Migration Assistant and backups don't copy it. Spike S2 showed this works in a signed app, and that the key can be a Secure Enclave key used directly as the TLS identity, so the agent uses a Secure Enclave key where the Mac has one and a data-protection software key otherwise. The Developer ID build is still to be checked (R-29).
- Hardware binding as a second check: the agent stores the Mac's hardware UUID next to its key. If it differs at startup, the agent creates a new identity and clears its paired devices, which must pair again.
- Paired-device records, grants and automations in the app container (`~/Library/Application Support/MacBridge`), file mode 0600.
- Webhook secrets in the Keychain.
- `devices.json` (devices and grants) is signed with an HMAC key kept in the Keychain. An edited or unsigned file is rejected, and the Mac app asks the user to restore a backup or pair again (4.15).
- Trusted-network fingerprints are salted hashes (ADR-019).
- Agent key rotation: the new key's fingerprint is announced as a `state.subscribe` event over sessions already authenticated with the old key, and companions add it as a second pin. The old key stays valid for 30 days. A device that does not connect in that time must pair again.

## 6.11 Network exposure

- The bridge listener opens only while the agent is enabled.
- Listen only on trusted networks, with one listener per trusted interface ([ADR-019](adr/ADR-019-Trusted-Networks.md)). The agent never listens on all interfaces. On a trusted interface, connections are still accepted only from private, link-local and user-VPN source addresses (FR-02); others are closed before TLS.
- USB pipes reach the listener over loopback and are not affected by network trust.
- Bonjour advertising only while the agent is enabled and only on trusted interfaces.
- `pair.claim` is accepted only while a pairing code is on screen.
- Pre-auth: 4 KiB frame limit, 10-second handshake deadline, 5 pairing claims per minute per source address (`auth.rate_limited`), at most 4 unauthenticated connections per source address and 16 in total. Connections over a limit, or from an address outside FR-02, are closed before TLS starts. Loopback is accepted because USB pipes arrive that way; it still needs mutual TLS. Implemented by `ConnectionGate` and `AddressPolicy.acceptsInbound`; tested end to end.
- After auth: 1 MiB frame limit, per-device request rate limits.
- No localhost HTTP admin surface (settings are native).

## 6.12 Privacy and telemetry

- No cloud account and no analytics.
- Metrics stay local unless the user enables an integration.
- Notifications avoid command output.
- Logs use `os.Logger` with private interpolation by default for identifiers and payloads.
- A visible way to stop monitoring and disconnect all devices (menu-bar item).
- Diagnostics: "Create diagnostics" in both apps writes a redacted file (versions, capability states, connection and error history, recent logs) that the user can choose to share. Nothing is sent automatically.
- The optional iCloud alerts (ADR-021) are the only feature that uses the internet. They are off by default.

## 6.13 macOS permissions

| Permission | Needed for | Behaviour when missing |
|---|---|---|
| Local Network (macOS 15+, iOS) | Listener, Bonjour, connecting to the Mac | Onboarding explains; discovery shows `discovery.local_network_denied` |
| Accessibility | Media keys, keyboard shortcuts | Capability reports `osPermissionRequired` |
| Automation (Apple Events) per target app | Music/Spotify control, System Events | Per-app `osPermissionRequired` |
| Files and Folders (Documents, Desktop, iCloud Drive, removable volumes) | Git repositories and `.xcresult` bundles in protected folders | Folders are chosen in an open dialog; a denied folder shows `osPermissionRequired` with guidance |
| Camera (iOS) | QR scanning | Paste-link fallback |
| Notifications | Alerts | In-app history only |

The agent never tries to bypass TCC, and asks for each permission only
when the user first enables a feature that needs it.

## 6.14 Security verification

- Fuzzing the framer and envelope decoder with malformed and oversized frames.
- Authentication and authorization negative tests for every operation.
- Pairing negative tests: reused code, expired code, wrong fingerprint, comparison mismatch, rejection, timeout.
- Replay and duplicate-request tests (idempotency across reconnect and agent restart).
- Revocation tests: open session closed, new session refused, owned automations disabled.
- TLS identity tests: wrong agent key, unknown client cert, expired device cert.
- USB: handshake tests, rogue local listener test.
- Webhook: bad signature, stale timestamp, replay, oversized body.
- Secret scanning in source and build artifacts.
- Dependency and supply-chain review.
- Manual review of every capability that can change host state.
- Trusted networks: the bridge port doesn't answer on an untrusted network.
- `git` against a repository with a hostile config runs no program.
- An edited `devices.json` is rejected.
- Agent identity changed: the companion refuses to connect and shows the warning.
- UI definitions over the limits, with unknown primitives, or bound to operations the agent doesn't list.

## 6.15 Agent-driven UI

Specified in [ADR-020](adr/ADR-020-Agent-Driven-Companion.md).

- Definitions come only from the pinned agent over the authenticated session. The companion never loads definitions from anywhere else.
- Data only: no code, scripts, HTML, URLs or remote images; icons are SF Symbol names.
- Limits from 4.14; a violation rejects the definition with `ui.definition_invalid`.
- No free-text or secure-text input in renderer level 1, so a definition can't imitate a password prompt.
- Flows that can't be defined remotely: pairing, identity changed, confirmation, permission explanations, diagnostics.
- Whether an action needs confirmation comes from the capability descriptor, not from the definition.
- Every action still goes through the agent's authorization on every call.
