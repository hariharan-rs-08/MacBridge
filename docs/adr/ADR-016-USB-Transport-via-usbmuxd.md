# ADR-016: USB Transport via usbmuxd

- **Status:** Accepted for Developer ID builds; ships after the checks in [7.8](../07-Connectivity-and-USB.md#78-remaining-usb-checks-phase-7)
- **Date:** 2026-12-10
- **Refines:** ADR-005 (USB behind transport abstraction)

## Context

Revision 1 treated USB as a feasibility question. The supported
channel between a Mac and an attached iPhone is usbmuxd, which only
lets the Mac connect to a TCP port on the iPhone. PhoneBox uses exactly
this with its iOS companion and has confirmed pairing reuse, panel
traffic and USB-to-Wi-Fi failover on an iPhone 16e with a macOS agent.

## Constraints

- No private frameworks (ADR-018).
- The same identities and TLS session as Wi-Fi; the cable must add no new trust.
- Other apps on the iPhone can connect to any loopback port the app opens.
- iOS suspends the app, and its listeners, in the background.

## Options considered

1. **usbmuxd with inverted direction** (iOS app listens on loopback, Mac dials in).
2. iPhone USB networking (Personal Hotspot over USB): depends on carrier and user settings.
3. External Accessory: for MFi accessories, not Macs.
4. MobileDevice.framework: private.

## Decision

Option 1, as specified in [7.4](../07-Connectivity-and-USB.md#74-usb-design):

- The iOS app listens on `127.0.0.1:47810` only while in the foreground and paired with at least one Mac.
- The agent speaks the usbmuxd protocol directly over `/var/run/usbmuxd` (`Listen`, `Connect`), using only devices with `ConnectionType` USB.
- Pipe handshake: `MacBridge-USB 1 <deviceID> <nonce>` → `AUTH <HMAC-SHA256(usbLinkKey, nonce)>` → `GO`. `usbLinkKey` is a random 256-bit key per device from pairing (ADR-013).
- The companion's normal TLS client connects to a loopback splice port chosen at random for each authenticated pipe. The splice accepts exactly one connection, and only if its source port is the one the app's own TLS client is using, then stops listening. The agent connects the pipe to its own listener. Mutual TLS runs end to end.
- 2 pipes per device (active + spare).
- Not available in any sandboxed build.

## As built and security review (Phase 7)

Built: `AgentUSB` (usbmuxd codec and client, USB-only devices, pipe
handshake, 2-pipe pool, splice into the agent's **loopback listener**,
which runs on every network so USB doesn't depend on network trust), and
the companion's `USBLink` (127.0.0.1:47810 in the foreground only,
single-use splice port bound to the app's own client port). The session
prefers USB and switches with a transport-switch reconnect (not
make-before-break: decision log).

| Threat | Mitigation in the build |
|---|---|
| Another Mac process dials the iPhone port through usbmuxd | Must answer `AUTH` with the HMAC of a fresh 256-bit nonce under `usbLinkKey`; checked in constant time; unknown or revoked device IDs get no key on the agent side |
| Another iPhone app connects to 127.0.0.1:47810 | It is just another pipe source: the link authenticates the Mac, not the caller, and pipes only feed the app's own TLS client |
| Another iPhone app connects to the splice port | Accepted only if its source port is the app's own TLS client's local port; the listener stops after one connection and closes after 10 s |
| A process on the Mac connects to the loopback bridge listener | Mutual TLS with SPKI pins and the pre-auth limits, as on Wi-Fi |
| Replay or tampering inside a pipe | TLS 1.3 end to end; the handshake lines carry no secrets |
| A hung pipe | Lines are at most 200 bytes, read byte by byte; connect and splice timeouts |

Open: the Developer ID build's access to `/var/run/usbmuxd` under the
hardened runtime is checked on devices ([test guide](../13-Test-Guide.md) 7.x).

## Consequences

- USB can pair without a QR code (added 2026-12-15, docs 7.4). The Mac sends its pairing link through the pipe and the claim runs through the splice; the pin, comparison code and approval on the Mac are unchanged.
  - **Risk:** another iPhone app listening on 127.0.0.1:47810 in the background, or another process on the Mac using usbmuxd, could offer its own key. It still can't make the real Mac show the matching comparison code, and iOS suspends background apps, so the comparison step is the control, as with a QR code shown by someone else.
  - A device paired over USB doesn't trust the Mac's network.
- **No comparison code over the cable (changed 2026-12-26, design S03USB).** When the claim arrives on the loopback listener, which only spliced USB pipes reach, the Mac's prompt reads "Allow this device?", with the device name, "Connected by cable", and Don't Allow / Allow. The iPhone shows "Confirm on your Mac. Choose Allow on <Mac>. No code is needed over the cable." The flag comes from the listener the claim arrived on, never from anything the device says. TLS pinning, the single-use pairing code and the approval on the Mac are unchanged.
  - **What changes:** the cable, together with the iPhone's own "Trust This Computer", becomes the proof of proximity in place of comparing six digits.
  - **Remaining risk:** another app on the same iPhone that listens on 127.0.0.1:47810 while MacBridge is in the foreground could offer its own key, and the Mac user would approve it by name only. iOS suspends background apps and the pipe pool needs the nonce handshake (above), so this needs a malicious app on the user's own trusted phone. Accepted for a personal tool that isn't on the App Store; revisit if the product is ever distributed more widely.
- USB works only while the app is in the foreground and the iPhone has trusted the Mac.
- The usbmuxd wire protocol is undocumented but stable and widely implemented (Xcode, libimobiledevice). It is a Tier 3 interface under ADR-018, with this ADR as its risk record. If it changes, the product falls back to Wi-Fi.
- The link port (47810) is fixed in both apps; a mismatch is a version-compatibility issue handled by `session.hello`. The splice port is random per pipe.
- On the Mac, only the agent of the user at the screen opens pipes (4.17).

## Security and privacy

- The data is protected by the end-to-end mutual TLS session. An app on the iPhone that connects to the loopback port can't impersonate the agent (it lacks the agent key) and never receives anything secret.
- The nonce handshake keeps such apps out of the pipe pool, and the single-use random splice port keeps them from taking the companion's place on a pipe.
- The key in the handshake is never sent; only an HMAC of a fresh nonce is.
- Control lines are bounded (256 bytes) and time-limited (5 s).
