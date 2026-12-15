# 7. Connectivity and USB

## 7.1 Strategy

One session protocol over several transports. Wi-Fi is the first
production path. USB runs the same TLS session through usbmuxd
([ADR-016](adr/ADR-016-USB-Transport-via-usbmuxd.md)). The PhoneBox
project has shown this USB method working between a macOS agent and an
iPhone 16e (see [document 11](11-Reference-PhoneBox.md)), so the USB
question has changed from "is it possible?" to "does it fit our
distribution and security model?". The answer is yes for Developer ID
builds and no for a sandboxed build.

## 7.2 Wi-Fi transport

Technologies:

- Network.framework `NWListener` (agent) and `NWConnection` (companion).
- Bonjour service `_macbridge._tcp`, default port 47800 (configurable; manual entry uses it).
- Listener and Bonjour only on trusted networks, one listener per trusted interface ([ADR-019](adr/ADR-019-Trusted-Networks.md)). Only the agent of the user at the screen listens (4.17).
- TLS 1.3 with mutual authentication (section 6.5).
- `NWProtocolFramer` with 4-byte length prefix (ADR-014).

Flow:

1. On a trusted network, the agent publishes `_macbridge._tcp` with a TXT record (`agentID`, protocol range).
2. The companion browses, matches `agentID` with its paired Macs and resolves the endpoint.
3. The companion connects with the agent's SPKI pin and its device certificate.
4. `session.hello` negotiates the version and returns capabilities.
5. Requests, responses and events flow over the session.

Required declarations:

| Platform | Key | Value |
|---|---|---|
| iOS | `NSLocalNetworkUsageDescription` | Why MacBridge talks to the Mac |
| iOS | `NSBonjourServices` | `_macbridge._tcp` |
| iOS | `NSCameraUsageDescription` | QR scanning |
| macOS | `NSLocalNetworkUsageDescription` | macOS 15+ applies Local Network privacy to Mac apps too |
| macOS | `NSAppleEventsUsageDescription` | Per-app media control (ADR-017) |

If Local Network access is denied, the companion shows a dedicated
screen with a link to Settings. It does not keep retrying silently.

## 7.3 USB: why it needs a special shape

An iOS app cannot open a USB connection to a Mac as if it were a
network interface. The supported channel between a Mac and an attached
iPhone is usbmuxd, the system daemon Xcode and Finder use. It allows
the **Mac to connect to a TCP port on the iPhone**, never the reverse.
So the direction is inverted:

- The **iOS app listens** on a loopback port.
- The **Mac agent dials in** through usbmuxd.
- The companion's TLS client then runs through that pipe end to end to the agent.

Other approaches were considered and rejected:

| Approach | Why not |
|---|---|
| Network over USB (iPhone USB Ethernet / Personal Hotspot) | Needs Personal Hotspot and a cellular plan setting; not reliable or under app control |
| External Accessory / MFi | For certified accessories, not Mac-to-iPhone |
| `iproxy` / libimobiledevice on the Mac | Extra install; usbmuxd can be spoken directly |
| Private frameworks (MobileDevice.framework) | Private API; ADR-018 forbids it in the core path |

## 7.4 USB design

```mermaid
sequenceDiagram
    participant A as Mac agent (AgentUSB)
    participant M as usbmuxd (/var/run/usbmuxd)
    participant L as iOS USB link (127.0.0.1:47810)
    participant T as iOS bridge client
    A->>M: Listen (attach/detach events)
    M-->>A: Attached {DeviceID, ConnectionType: USB}
    A->>M: Connect {DeviceID, PortNumber 47810}
    M-->>L: TCP connection appears on loopback
    L-->>A: MacBridge-USB 1 <deviceID> <nonce>
    A-->>L: AUTH <HMAC-SHA256(usbLinkKey, nonce)>
    L->>L: Verify (constant time); pipe joins pool
    T->>L: Connect 127.0.0.1:<random splice port, single use>
    L-->>A: GO
    A->>A: Splice pipe to own TLS listener
    T-->>A: Mutual TLS + session.hello, end to end
```

Details:

- **usbmuxd protocol.** 16-byte little-endian header (length, version 1 = XML plist, message type 8, tag) followed by a plist. `ListDevices` and `Listen` find devices; `Connect` takes the device ID and the port in network byte order; after a `Result` of 0 the socket is a raw pipe. Only entries with `ConnectionType` `USB` are used (Wi-Fi-synced devices are also listed, as `Network`).
- **Handshake.** Control lines are read one byte at a time so no TLS byte that follows is swallowed. `usbLinkKey` is a random 256-bit key per device, created at pairing and stored in both Keychains. It keeps other apps on the iPhone, which can also reach the loopback port, out of the pipe pool. It is not what protects the data: that is the TLS session inside, which another app can't impersonate without the agent's key.
- **Local splice.** Network.framework does not offer a supported way to start TLS on a connection that a listener accepted. So, as in PhoneBox, the USB link splices a second loopback connection into the pipe. For each authenticated pipe the link opens a splice listener on a random port and accepts exactly one connection: it checks that the connection's source port is the local port of the app's own TLS client, which runs in the same process, and then stops listening. Another app can't take the pipe, and couldn't read anything through it anyway. The bridge client uses the same `NWConnection` + TLS code for both transports; only the endpoint differs.
- **Agent side.** After `GO`, the agent connects the pipe to its own bridge listener on loopback and copies bytes in both directions. It marks that connection as USB by its source port, so the device list shows the real transport. Loopback connections are accepted by the address filter, which is safe because mutual TLS still applies.
- **Pool size.** One long-lived session needs one pipe. The agent keeps 2 pipes (one spare, so a reconnect does not wait for usbmuxd).
- **Lifecycle.** The USB link runs only while the app is in the foreground. On the Mac, only the agent of the user at the screen dials devices (4.17). The iPhone must be unlocked and must have trusted the Mac ("Trust This Computer") once.
- **Pairing over the cable (no QR code).** An unpaired companion still listens in the foreground. On a pipe it says `MacBridge-USB 1 PAIR`, and the Mac answers `MAC <agentID> <base64 name>`, which carries nothing secret. The iPhone shows "*name* is connected by cable" with **Pair over USB**. A tap sends `OFFER?`. The Mac opens a pairing window, or reuses the code of the one on screen, and answers `OFFER <pairing link>`: the same link as the QR code, possibly with no addresses. The iPhone says `GO` and runs the normal pairing claim through the splice: TLS with the agent's key pinned from the offer, the comparison code on both screens, and approval on the Mac. Pairing over USB doesn't trust the Mac's current network (ADR-019), so Wi-Fi to that Mac works only on a trusted network.
  - **Mac side:** each attached device has one supervisor task that keeps 2 pipes while they work. While they fail, it probes with 1 pipe and waits 1, 2, 4, then 8 s between dials.

## 7.5 Transport abstraction

```swift
public protocol BridgeTransport: Sendable {
    var kind: TransportKind { get }                      // .wifi, .usb
    func open(to endpoint: AgentEndpoint) async throws -> FramedConnection
}

public protocol FramedConnection: Sendable {
    func send(_ frame: Data) async throws
    var frames: AsyncThrowingStream<Data, Error> { get }
    func raiseLimit() async throws      // after session.hello: inbound frames up to 1 MiB
    func close()                        // the reason travels earlier, in a goodbye message
}
```

Application use cases see only `FramedConnection`. TLS identity, framing
and the USB splice are inside `BridgeTransport`.

## 7.6 Transport selection and switching

- Prefer USB when the USB link has an authenticated pipe; otherwise Wi-Fi.
- **USB appears while connected over Wi-Fi:** open a new session over USB (make before break), re-subscribe, then send `goodbye(transportSwitch)` on the Wi-Fi session. In-flight requests finish on the old session.
- **USB disappears:** reconnect over Wi-Fi at once, without backoff.
- At most one active session per companion per Mac, except during the switch.
- Every switch repeats mutual TLS and `session.hello`. Commands follow the retry rule in 4.7; nothing is replayed blindly.

## 7.7 Multi-Mac selection and failover

A companion can be paired with several Macs (for example a desktop and a
laptop, or a dual-boot machine). The policy, adapted from PhoneBox's
tested `Failover` rules and kept in `BridgeCore` with an injected clock:

- One failed request does not trigger failover. Only when the selected Mac has answered nothing for **30 s** are the other paired Macs probed.
- Probes that find nobody back off: 4 s, 8 s, 16 s, 32 s, then every 60 s.
- While showing a Mac other than the user's choice, the user's choice is probed every **15 s**, and the app goes back to it as soon as it answers.
- Returning to the foreground resets the failure window.
- A request is never resent to a different Mac.

## 7.8 Remaining USB checks (Phase 7)

PhoneBox's evidence covers the protocol and basic failover. Before
shipping, confirm in our stack:

1. Session setup time over USB, and latency compared with Wi-Fi.
2. Behaviour when the Mac sleeps, the iPhone locks, or the cable is pulled mid-request.
3. Two iPhones attached at once.
4. That the Developer ID Mac app can reach `/var/run/usbmuxd` with hardened runtime on every supported macOS version.
5. Two macOS users logged in at once: only the active user's agent opens pipes, and switching users hands the device over cleanly.

## 7.9 Decision gate

Wi-Fi is enough for the first usable release. USB ships after the
checks in 7.8 pass and the security review of ADR-016 is complete. USB
is never offered in a sandboxed build.
