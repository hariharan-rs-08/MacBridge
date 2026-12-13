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

## Consequences

- USB needs a QR pairing first (over Wi-Fi). USB-only pairing is possible later, because the claim is transport-independent, but is out of scope.
- USB works only while the app is in the foreground and the iPhone has trusted the Mac.
- The usbmuxd wire protocol is undocumented but stable and widely implemented (Xcode, libimobiledevice). It is a Tier 3 interface under ADR-018, with this ADR as its risk record. If it changes, the product falls back to Wi-Fi.
- The link port (47810) is fixed in both apps; a mismatch is a version-compatibility issue handled by `session.hello`. The splice port is random per pipe.
- On the Mac, only the agent of the user at the screen opens pipes (4.17).

## Security and privacy

- The data is protected by the end-to-end mutual TLS session. An app on the iPhone that connects to the loopback port can't impersonate the agent (it lacks the agent key) and never receives anything secret.
- The nonce handshake keeps such apps out of the pipe pool, and the single-use random splice port keeps them from taking the companion's place on a pipe.
- The key in the handshake is never sent; only an HMAC of a fresh nonce is.
- Control lines are bounded (256 bytes) and time-limited (5 s).
