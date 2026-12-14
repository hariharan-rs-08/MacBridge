# MacBridge Lab

The Phase 0 spikes S1–S7 in one Swift package, **MacBridgeLab**. Each spike
asked one question before the product was built; what proved itself was
promoted into `Packages/`. Nothing in the product depends on this package.

| Spike | Question | Lab code | Result |
|---|---|---|---|
| S1 | Mutual TLS 1.3 with self-signed P-256 keys and SPKI pins, Mac ↔ iPhone | `LabTLS`, `mblab tls`, app **LabPairing** | [S1](Results/S1-MutualTLS.md) |
| S2 | Mac key in the data-protection Keychain and Secure Enclave | app **LabKeyStorage** (uses `LabTLS`) | [S2](Results/S2-MacKeyStorage.md) |
| S3 | Recognise a network by its router, without Location permission | `mblab net` | [S3](Results/S3-NetworkFingerprint.md) |
| S4 | Active user, lock and sleep signals | `mblab session` | [S4](Results/S4-SessionState.md) |
| S5 | Agent-defined widgets drawn natively and safely | `LabRenderer`, `LabRendererUI`, app **LabGallery** | [S5](Results/S5-Renderer.md) |
| S6 | Correct CPU, memory, disk, network and battery figures at low cost | `mblab metrics` | [S6](Results/S6-Metrics.md) |
| S7 | What media control can see (volume, mute, media keys, players) | `mblab media` | [S7](Results/S7-Media.md) |

## Layout

```
Lab/
├── Package.swift          MacBridgeLab (macOS 15, iOS 18)
├── Sources/
│   ├── LabTLS/            S1: identities, TLS listener and client, pairing link
│   ├── LabRenderer/       S5: widget models, limits, validation, sample catalog
│   ├── LabRendererUI/     S5: SwiftUI views for the widgets
│   └── mblab/             the lab command-line tool (TLS/, Network/, Session/, Metrics/, Media/)
├── Tests/LabRendererTests/
├── Apps/project.yml       LabPairing (iOS), LabKeyStorage (macOS), LabGallery (iOS) + UI tests
└── Results/               what each spike found, S1–S7
```

## The command-line tool

From the repository root:

```sh
xcrun swift build --package-path Lab          # once
Lab/.build/debug/mblab                        # list the commands
```

| Command | Spike | Does |
|---|---|---|
| `mblab tls selftest` | S1 | Every TLS case on 127.0.0.1 (pinned, unknown, wrong pin, no certificate), then 20 timed handshakes |
| `mblab tls qrtest` | S1 | Terminal QR code round trip and malformed-link rejection |
| `mblab tls server [--port N] [--allow PIN]… [--host ADDR]… [--qr large\|compact\|none] [--open-qr]` | S1 | Test server for LabPairing; prints a QR code |
| `mblab tls client --host H [--port N] --pin PIN` | S1 | One round trip with a fresh identity |
| `mblab net [--show]` | S3 | Current network fingerprint (`--show` unmasks the router address) |
| `mblab net watch` | S3 | One line per network change |
| `mblab session` | S4 | Logs active-user, lock, unlock and sleep signals |
| `mblab metrics` (or `report`) | S6 | Compares every metric with `top`, `vm_stat`, `netstat`, `df` and `pmset`, PASS/FAIL per check |
| `mblab metrics watch` | S6 | Activity Monitor-style figures every 2 s |
| `mblab metrics loadtest` | S6 | Busies 2 cores and allocates 512 MB, checks the readers see it (needs an otherwise quiet Mac) |
| `mblab metrics cost [N]` | S6 | CPU cost of sampling for N seconds |
| `mblab media` | S7 | Read-only: output device, volume, mute, Accessibility, Music/Spotify, `shortcuts` |

The TLS commands create short-lived software identities labelled
`macbridge.lab.*` in the login Keychain and delete them afterwards.

## The apps

```sh
cd Lab/Apps
xcodegen generate
open MacBridgeLab.xcodeproj
```

Signing comes from `Config/Signing.local.xcconfig`, as for the product apps.

- **LabPairing** (iPhone, iPad): run `mblab tls server` on the Mac, then
  **Scan Mac QR and connect**. The camera app also opens `macbridge-lab://` links.
- **LabKeyStorage** (Mac): needs a development team even to run, because the
  data-protection Keychain requires a keychain access group.
  `open LabKeyStorage.app --args --autorun --quit` runs every check and writes
  `~/Library/Application Support/MacBridgeLab/s2-result.txt`.
- **LabGallery** (iPhone, iPad): every sample widget, the validation report and
  the action log. The LabGallery scheme also runs `LabGalleryUITests`.

## Tests

```sh
xcrun swift test --package-path Lab           # LabRendererTests
```

The lab isn't part of CI or `scripts/test-all.sh`; it's kept for reference and
for re-running a spike's checks by hand.
