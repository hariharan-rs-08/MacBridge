# S7: Media control

> Now part of the MacBridgeLab package, see [`Lab/README.md`](../README.md). Commands written `mblab …` run the lab tool: `xcrun swift run --package-path Lab mblab …` from the repository root. Names were updated when the spikes were merged; the findings are as recorded.

- **Question:** On this Mac, can the agent read and set volume and mute through CoreAudio for the current output, send media keys, and reach Music/Spotify through Apple Events? (ADR-017, FR-07)
- **Status:** Read-only checks passed (2026-12-13). Sending events and Apple Events needs the user's Accessibility and Automation permission, so those checks are in the [test guide](../../docs/13-Test-Guide.md) (section 3).
- **Run:** `mblab media` (sends nothing, asks for nothing).

## Results

| Check | Result |
|---|---|
| Default output device | Bluetooth headphones (transport `blue`) |
| Volume on the main element | **absent** |
| Volume on channel 1 | 0.56, settable |
| Mute (main element) | off, settable |
| First CoreAudio reads | about 95 ms (cold); later reads are fast |
| Accessibility trust | already granted to the terminal on this Mac (the app asks on first media-key use) |
| Music / Spotify | Music installed; Spotify not installed |
| `/usr/bin/shortcuts` | present |

## Findings

1. **Many outputs have no main volume element** (Bluetooth here; some USB devices too): volume lives on channels 1 and 2. The agent reads the main element first, else the average of channels 1–2, and sets every settable channel to the same value. An output with neither reports `unsupported` (FR-07).
2. **The default output changes** (headphones connect, AirPlay): the agent listens for `kAudioHardwarePropertyDefaultOutputDevice` and the device's volume/mute, and publishes the new state; the volume widget follows the current output.
3. Spotify not installed: per-app controls are offered only for installed apps (`unsupported` otherwise).

## Decision

ADR-017 stands. Built in Phase 3 (`AgentCapabilities`): CoreAudio volume and mute with the channel rule above; media keys through system-defined key events (Accessibility); Music and Spotify through fixed scripts (Automation, asked on first use).
