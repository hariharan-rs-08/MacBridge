Contents

1. [About](#about)
2. [How it fits](#architecture)
3. [Status](#status)
4. [Before you start](#prereqs)
5. [Set up](#setup)
6. [Run the Mac app](#run-mac)
7. [Run the iPhone app](#run-ios)
8. [Pair and use](#pair)
9. [Test](#test)
10. [Release](#release)
11. [The lab](#lab)
12. [Repository map](#map)
13. [Troubleshooting](#trouble)

github.com/hariharan-rs-08/MacBridge

# MacBridge

See and control your Mac from your iPhone or iPad, on your own network or over a USB cable. A menu-bar agent on the Mac serves live activity, controls, dashboards and automations; a thin universal companion app draws what the Mac defines. No server, no account, nothing on the internet.

macOS 15+ · iOS 18+ Swift 6 · SwiftUI mutual TLS 1.3, pinned keys no App Store 20 Swift packages

## How it fits together

The Mac does the work and defines the screens; the iPhone authenticates, renders and asks. New features ship by updating the Mac app.

```mermaid
flowchart LR
  subgraph iPhone["iPhone / iPad · MacBridge"]
    UI["SwiftUI screenspairing, status, settings"]
    R["Renderer level 114 building blocks"]
    S["CompanionSessionstate machine, reconnect"]
    L["USB link127.0.0.1:47810"]
  end
  subgraph Mac["Mac · MacBridge menu-bar agent"]
    A["AgentServerTLS listener :47800, router"]
    F["Featuresmetrics, controls, developer,dashboards, automations"]
    W["Webhooks127.0.0.1:47801"]
    U["USB bridgevia usbmuxd"]
  end
  S -- "Wi-Fi: mutual TLS, pinned keys" --> A
  S -- "USB: same TLS through a pipe" --> L
  U -- "pipe, HMAC with usbLinkKey" --> L
  A --> F
  W --> F
  F -- "widget catalog + data" --> R
```

### Trust

- Pairing: QR code with a one-time code, the same 6-digit check on both screens, approval on the Mac.
- Every session is mutual TLS with both keys pinned; the Mac key lives in the Secure Enclave.
- The network listener only runs on networks you trust; USB works everywhere.

### Permission

- A device starts with "See activity". Everything else is granted per device on the Mac.
- Apps and Shortcuts come from your own lists; quitting an app asks for Face ID.
- No shell, no free text into scripts; every command is audited.

## Where the project stands

All phases are built and pushed. The full local test run and the device tests come next, planned together.

| Phase | What it delivers | State |
| --- | --- | --- |
| 0 | Spikes S1–S7, ADRs, repository, CI | Done |
| 1 | Secure session, pairing, stores, discovery, trusted networks, both apps, renderer, diagnostics | Built and tested |
| 2 | CPU, memory, disk, network, battery and thermal monitoring | Built and tested |
| 3 | Volume, mute, media keys, Music/Spotify, apps, Shortcuts, grants, audit log | Built and tested |
| 4 | Dashboard builder, iPad layout, offline cache, import/export | Built and tested |
| 5 | Developer dashboard: test results, simulators, repositories, builds | Built |
| 6 | Automations, macros, webhooks, alerts | Built |
| 7 | USB through usbmuxd | Built |
| 8 | Release and install scripts, Sparkle, localization, guides | Built |
| Next | Full automated run, then device checks from `docs/13-Test-Guide.md` | To plan |

## Before you start

| Needed | Why |
| --- | --- |
| A Mac with macOS 15 or later | Runs the agent; built and checked on Apple silicon |
| Xcode with Swift 6 and the macOS 15 / iOS 18 SDKs | Builds both apps; use `xcrun swift` so Xcode's toolchain is used |
| XcodeGen | Generates `MacBridge.xcodeproj` from `project.yml` (the project file isn't committed) |
| An Apple developer team | Signing. The Mac app's Keychain and Secure Enclave key need a signed app; the iPhone app needs it to install on a device |
| An iPhone or iPad with iOS 18 or later | The companion. The simulator works for screens; pairing needs a real network |
| GitHub CLI (optional) | CI status and draft releases |

```
# XcodeGen and the GitHub CLI
brew install xcodegen gh
```

## Set up the project

1. ### Clone

   ```
   git clone https://github.com/hariharan-rs-08/MacBridge.git
   cd MacBridge
   ```
2. ### Add your signing settings

   Personal values stay in `Config/Signing.local.xcconfig`, which git ignores. Set your team ID and a bundle-ID prefix you own.

   ```
   cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig
   open -e Config/Signing.local.xcconfig
   ```

   ```
   // Config/Signing.local.xcconfig
   DEVELOPMENT_TEAM = YOURTEAMID
   MACBRIDGE_BUNDLE_PREFIX = com.yourname.macbridge
   // Optional exact IDs; default: <prefix>.mac and <prefix>.ios
   // MACBRIDGE_BUNDLE_ID_MAC = com.yourname.macbridge
   // Optional, release builds only (Sparkle updates)
   // MACBRIDGE_APPCAST_URL = https://…/appcast.xml
   // MACBRIDGE_UPDATE_KEY = <EdDSA public key>
   ```
3. ### Generate the Xcode project

   ```
   scripts/bootstrap.sh
   open MacBridge.xcodeproj
   ```

   Two schemes appear: `MacBridge-macOS` and `MacBridge-iOS`. Run `scripts/bootstrap.sh` again whenever `project.yml` changes.
4. ### Check the package rules

   Which package may depend on which is enforced by a script (CI runs it too).

   ```
   python3 scripts/check-dependencies.py
   ```

## Run the Mac app

In Xcode: choose `MacBridge-macOS` › My Mac › Run. MacBridge appears in the menu bar. From the terminal:

```
# Signed build (the Keychain and Secure Enclave need a signed app)
xcodebuild -project MacBridge.xcodeproj -scheme MacBridge-macOS \
  -destination "platform=macOS" -derivedDataPath build/mac -allowProvisioningUpdates build
open build/mac/Build/Products/Debug/MacBridge.app
```

### Self-check without opening windows

Starts the agent headless, writes a JSON report and quits. It changes no settings.

```
build/mac/Build/Products/Debug/MacBridge.app/Contents/MacOS/MacBridge --self-check /tmp/mb.json
cat /tmp/mb.json
```

Expect `keyStorage: secureEnclave`, `storeProblem: none`, and `sharing: on(port: …)` on a trusted network (`untrustedNetwork` before you trust it).

### What the Mac app uses

| Port / path | Purpose |
| --- | --- |
| 47800 (TLS) | Bridge listener, trusted networks only; Bonjour `_macbridge._tcp` |
| 127.0.0.1:random | Loopback listener that USB pipes reach |
| 127.0.0.1:47801 | Webhooks, off by default |
| \~/Library/Application Support/MacBridge | Signed devices, networks, dashboards, automations, settings; audit log |

## Run the iPhone and iPad app

### Simulator

In Xcode: `MacBridge-iOS` › an iPhone or iPad simulator › Run. To preview any screen without a Mac, pass a demo argument:

```
xcodebuild -project MacBridge.xcodeproj -scheme MacBridge-iOS \
  -destination "platform=iOS Simulator,name=iPhone 16" -derivedDataPath build/sim build
xcrun simctl launch booted <your iOS bundle ID> -demo connected
# other screens: welcome · awaiting · problem · reconnecting · asleep
#                unreachable · update · identity · removed
```

### A real device

Connect and unlock the iPhone, trust the Mac, then:

```
scripts/install-ios.sh            # first connected device
scripts/install-ios.sh <device>   # an ID from: xcrun devicectl list devices
```

Development builds expire with their provisioning profile. The app warns 14 days before and shows the date in Settings; run the script again to renew.

## Pair and use

1. ### Mac

   Menu bar › MacBridge › **Pair a Device…**. macOS asks about the local network: choose Allow. Pairing also trusts the network the Mac is on.
2. ### iPhone

   Open MacBridge › **Scan Code** (or **Copy Pairing Link** on the Mac and **Paste** on the iPhone).
3. ### Compare and allow

   Both screens show the same six digits. Click **Allow** on the Mac. The dashboard opens with Activity and Controls pages.
4. ### Grant more

   Mac › **Devices…**: turn on Launch apps, Media control, Run Shortcuts, Quit apps, developer status or simulators per device. **Settings…** holds networks, the app and Shortcut lists, the locked-screen rules and the developer dashboard. **Automations…** creates automations and webhooks.

The full walkthrough is in `docs/user-guide.md`.

## Test

Unit and end-to-end tests run per package with `swift test`. The end-to-end suite runs a real agent and real companion sessions over mutual TLS on 127.0.0.1.

```
# Every package (what CI runs)
scripts/test-all.sh

# One package
xcrun swift test --package-path Packages/IntegrationTests
```

### Optional suites

| Variable | Turns on |
| --- | --- |
| `MACBRIDGE_KEYCHAIN_TESTS=1` | Tests against the real login Keychain (off in CI, where the Keychain can be locked) |
| `MACBRIDGE_BONJOUR_TESTS=1` | The Bonjour browser test; macOS hides browse results from unsigned command-line test runs |
| `MACBRIDGE_WRITE_FIXTURES=1` | Writes protocol fixtures for new operations (existing ones are never overwritten) |

```
MACBRIDGE_KEYCHAIN_TESTS=1 scripts/test-all.sh
```

### On devices

`docs/13-Test-Guide.md` lists 70+ checks in eight sections (pairing, monitoring, controls, dashboards, developer, automations, USB, release), each with the expected result. To report a bug, attach the diagnostics export from both apps: Mac menu › **Export Diagnostics…**, iPhone Settings › **Prepare Diagnostics**. Exports hold no keys, pairing links or full addresses.

## Release

```
# Mac: archive → Developer ID → notarize → staple → appcast entry → draft release
# Without a Developer ID certificate it stops after a development zip.
NOTARY_PROFILE=MacBridge scripts/release-mac.sh

# Profile the Mac app with Instruments (CPU, memory, energy)
scripts/profile-mac.sh build/mac/Build/Products/Debug/MacBridge.app 120
```

Store the notarization credentials once with `xcrun notarytool store-credentials MacBridge`. Sparkle updates stay off until `MACBRIDGE_APPCAST_URL` and `MACBRIDGE_UPDATE_KEY` are set for release builds.

## The lab: MacBridgeLab

The Phase 0 spikes, merged into one package in `Lab/`. The product doesn't depend on it; use it to rerun a spike's checks by hand.

```
xcrun swift build --package-path Lab
Lab/.build/debug/mblab                # list the commands
Lab/.build/debug/mblab tls selftest   # S1 mutual TLS cases on 127.0.0.1
Lab/.build/debug/mblab net            # S3 network fingerprint
Lab/.build/debug/mblab metrics watch  # S6 figures every 2 s
Lab/.build/debug/mblab media          # S7 read-only media checks
```

| Spike | Lab code | Command or app |
| --- | --- | --- |
| S1 Mutual TLS | `LabTLS` | `mblab tls`, app LabPairing (iOS) |
| S2 Mac key storage | `LabTLS` | app LabKeyStorage (macOS) |
| S3 Network fingerprint | in `mblab` | `mblab net [watch]` |
| S4 Session state | in `mblab` | `mblab session` |
| S5 Renderer | `LabRenderer`, `LabRendererUI` | app LabGallery (iOS) + UI tests |
| S6 Metrics | in `mblab` | `mblab metrics [report\|watch\|loadtest\|cost N]` |
| S7 Media | in `mblab` | `mblab media` |

The apps: `cd Lab/Apps && xcodegen generate && open MacBridgeLab.xcodeproj` (signing from `Config/Signing.local.xcconfig`). Details are in `Lab/README.md`.

## Repository map

| Path | What's there |
| --- | --- |
| `Apps/MacBridge-macOS` | Menu-bar app: screens, settings, composition of the feature packages |
| `Apps/MacBridge-iOS` | Universal companion: pairing, status, dashboard, settings |
| `Packages/Bridge*` | Shared: protocol and widget models, state machine, keys and pins, TLS and framing, Bonjour, test support |
| `Packages/Agent*` | Mac only: server and router, runtime, stores, host controller, monitoring, controls and developer tools, catalog and dashboards, automations, USB |
| `Packages/Companion*` | iPhone only: session and USB link, app controller, renderer, offline cache |
| `Packages/IntegrationTests` | End-to-end tests: both sides over real TLS, plus compatibility fixtures from released companions |
| `Lab/` | MacBridgeLab: the Phase 0 spikes S1–S7 in one package. The `mblab` tool, three lab apps, and each spike's result in `Lab/Results/` |
| `docs/` | Requirements, design, security, roadmap, decision log, test guide, user guide, privacy notes, ADRs |
| `scripts/` | bootstrap, dependency check, test-all, release, iOS install, profiling |

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `swift` complains about a missing toolchain | Use `xcrun swift …`; the scripts already do |
| Keychain errors when running the Mac app from an unsigned build | Build with your team (`-allowProvisioningUpdates`); the data-protection Keychain needs a signed app with its access group |
| Menu says "Sharing paused on this network" | Choose **Share on This Network** if it's yours, or pair a device (that trusts it) |
| The iPhone can't find the Mac | Same Wi-Fi? Local Network allowed for MacBridge on both? Paste the pairing link, or use USB |
| "… identity has changed" on the iPhone | The Mac's key changed (reinstall or a new Mac). Pair again from the Mac |
| The disk fills up | Each package keeps a 300–500 MB `.build`; delete the ones you aren't using: `rm -rf Packages/*/.build` |
| Starting over on a Mac | Quit MacBridge, remove `~/Library/Application Support/MacBridge`, and delete the `com.macbridge` items in Keychain Access. Devices must pair again |

Detailed design: `docs/README.md` · decisions taken by default and open questions: `docs/10-Risks-and-Decision-Log.md`.