# ADR-019: Trusted Networks

- **Status:** Accepted (the network fingerprint needs the Phase 0 spike)
- **Date:** 2026-12-10
- **Refines:** ADR-006 (Bonjour discovery), FR-02

## Context

The address filter in FR-02 accepts private ranges only, but café,
hotel and office guest networks use the same ranges. On those networks
the agent would:

- accept connections to its pre-authentication interface from strangers;
- broadcast a stable `agentID` and the Mac's name, which lets anyone on
  the network recognise the same Mac again later and see that MacBridge
  is installed.

## Options considered

| Option | For | Against |
|---|---|---|
| Keep listening everywhere, rely on mutual TLS | Simple | Exposure and tracking remain |
| Trust by Wi-Fi name (SSID, CoreWLAN) | Familiar to users | Needs Location permission since macOS 14; names are not unique ("NETGEAR", "Home"); no Ethernet support |
| Changing Bonjour tag only paired devices recognise | Hides the Mac from passive Bonjour watchers | Anyone who connects still gets the agent's fixed certificate, so it does not prevent tracking; adds key management |
| **Listen only on trusted networks, recognised by a router fingerprint** | Removes exposure and tracking together; no permission; works on Ethernet | Users must trust each new network once; a spoofed fingerprint only returns to today's level |

## Decision

### Network fingerprint

- `fingerprint = SHA-256(localSalt ‖ interfaceType ‖ gatewayHardwareAddress ‖ subnetPrefix)`.
- The router's hardware address comes from the BSD routing table (`sysctl` with `NET_RT_FLAGS` / `RTF_LLINFO`, NDP for IPv6), so no macOS permission is needed. This is a public BSD interface (Tier 1 under ADR-018).
- `localSalt` is random per Mac, so stored fingerprints reveal nothing about the networks.
- Only the hash and a user label are stored.
- If the router address can't be read, the fingerprint falls back to `interfaceType ‖ subnetPrefix`, and the label shows "less certain".

### Behaviour

- On a trusted network, the agent opens one bridge listener and Bonjour advertisement **per trusted interface** (`NWParameters.requiredInterface`). It does not listen on all interfaces and filter afterwards.
- On an untrusted network, nothing listens and nothing is advertised. A connection attempt gets no answer.
- Pairing a device trusts the network the Mac is on at that moment.
- On a new network the menu-bar icon shows "Sharing paused on this network" with **Share on this network**. There is no pop-up.
- Settings lists trusted networks with labels and Remove. Changes go to the audit log.
- Advanced option "Share on every network", off by default.
- VPN interfaces (`utun`, for example Tailscale) have no router address. They are trusted by a separate per-interface switch, off by default (VPN use stays out of scope, 2.5).
- **USB is never affected.** USB pipes do not use the network listener's trust check.
- The companion that can't find a paired Mac shows: "If your Mac is on a new network, choose Share on this network in its menu bar."
- Network changes are detected with `NWPathMonitor`; listeners start and stop within 2 s.

### Pairing window

Independent of trust, `pair.claim` is accepted only while a pairing code
is on screen. Outside that window a pre-auth session may send only
`session.hello`.

### As built (Phase 1)

- `AgentHost`: `RoutingTable` (from S3), `ObservedNetwork` and its salted
  fingerprint, `NetworkTrust` in a **signed** `networks.json` (an edited
  file is refused and nothing is trusted), `SystemNetworkProvider`
  (`NWPathMonitor` for changes and the interface type).
- `AgentController` serves only when the current network is trusted (or
  "Share on every network" is on), with the listener bound to that
  network's interface (`requiredInterface`); otherwise the menu shows
  "Sharing paused on this network" with **Share on This Network**. Path
  changes stop or restart the listener. Pairing trusts the current network.
- One listener on the default-route interface. A loopback listener for USB
  pipes comes with Phase 7.
- Settings (M7): list, rename, remove, "Share on every network".

## Consequences

- At home nothing changes for the user after the first pairing.
- At a café the Mac is silent on the network; USB still works.
- A replaced router causes one more "Share on this network" step.
- Bonjour keeps the fixed `agentID` in its TXT record, because it is only advertised on trusted networks.

## Phase 0 evidence

Spike S3 ([`Spikes/S3-NetworkFingerprint/RESULT.md`](../../Spikes/S3-NetworkFingerprint/RESULT.md)): on home Wi-Fi the router's hardware address is read from the routing tables in about 1 ms, matches `arp`, and the fingerprint is stable across reads. Two rules came out of it: the interface type must always come from `NWPathMonitor`, and tunnel interfaces (`utun`, `ipsec`, `ppp`, …) are skipped because the IPv6 default route can go through one. Other networks (second Wi-Fi, Ethernet, Personal Hotspot, IPv6-only) are still to be run.

## Security and privacy

- Trust reduces exposure; it is not authentication. Someone who copies a home router's hardware address and subnet makes the Mac listen again, which only returns it to the protection of mutual TLS.
- macOS itself advertises the computer's name through its own Bonjour services. MacBridge adds nothing to that on untrusted networks.
- Stored fingerprints are salted hashes.
