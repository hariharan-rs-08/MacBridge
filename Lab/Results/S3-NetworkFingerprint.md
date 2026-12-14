# S3: Recognise a network by its router

> Now part of the MacBridgeLab package, see [`Lab/README.md`](../README.md). Commands written `mblab …` run the lab tool: `xcrun swift run --package-path Lab mblab …` from the repository root. Names were updated when the spikes were merged; the findings are as recorded.

- **Question:** Can the Mac recognise "the same network" without Location permission, by reading the router's hardware address from the BSD routing tables, reliably on Wi-Fi, Ethernet, iPhone Personal Hotspot, mesh Wi-Fi and IPv6-only networks? Is a change noticed within 2 s? (ADR-019, R-28)
- **Status:** Home Wi-Fi **passed** (2026-12-13). Other networks **pending**.

## Method

`mblab net` (Swift, no third-party code, no permissions):

- Default gateway: `sysctl` `CTL_NET/PF_ROUTE/NET_RT_FLAGS/RTF_GATEWAY`, the route with an all-zero destination.
- Router hardware address: `NET_RT_FLAGS/RTF_LLINFO` (the ARP table for IPv4, NDP for IPv6), matched to the gateway. If the entry has expired, one UDP datagram to the gateway's discard port makes the kernel resolve it, then up to 1 s of retries.
- Interface type (Wi-Fi/Ethernet) from `NWPathMonitor`; subnet from `getifaddrs`.
- `fingerprint = SHA-256(localSalt ‖ type ‖ routerAddress ‖ subnet)`, first 16 hex digits shown. Without a router address: "less certain".
- The router address is printed masked (`b4:86:18:xx:xx:xx`) unless `--show`.

Commands: `mblab net` (once) and `mblab net watch` (a line per network change).

## Results

| Network | Device | Stable across reads | Router address readable | Read time | Change detected |
|---|---|---|---|---|---|
| Home Wi-Fi (en0) | MacBook, Apple silicon, macOS 26.7.3 | yes (one-shot ×5 and watch identical) | yes; matches `arp -n <gateway>` | 0.4–1.0 ms | initial path update → fingerprint in < 1 ms |
| Second Wi-Fi network | | pending | | | |
| Ethernet | | pending | | | |
| iPhone Personal Hotspot (iPhone 14 Plus) | | pending | | | |
| Mesh Wi-Fi (if available) | | pending | | | |
| IPv6-only (Internet Sharing with NAT64) | | pending | | | |
| Same network after Wi-Fi off/on and after a restart | | pending | | | |

## Findings so far

1. **The interface type must come from the same source every time.** The first version labelled the interface `en` when run once and `wifi` in watch mode, so the same network had two fingerprints. Both modes now read the type from `NWPathMonitor`. The product must too.
2. **IPv6 default routes can go through tunnels.** On this Mac the IPv6 default route is via `utun0`. Tunnel interfaces (`utun`, `ipsec`, `ppp`, `gif`, `stf`) are skipped, matching ADR-019's separate VPN switch.
3. Reading the routing tables is fast (about 1 ms), so it can run on every path change.

## Steps for you

On each network in the table: connect, run `mblab net watch`, wait for the first line, toggle Wi-Fi off and on once, then press Ctrl-C. Send the lines; the router address stays masked.

## Decision

Pending the other networks. If the router address is readable everywhere, ADR-019 stands as written; if not on some networks, those use the "less certain" fingerprint (type + subnet) and may ask "Share on this network" more often.
