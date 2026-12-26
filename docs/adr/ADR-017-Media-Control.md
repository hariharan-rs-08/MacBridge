# ADR-017: Media Control Strategy

- **Status:** Accepted
- **Date:** 2026-12-10

## Context

Revision 1 put "media control" in the MVP without naming an API. macOS
has no public API for reading or controlling the system-wide Now
Playing session. The private MediaRemote framework does this, but since
macOS 15.4 only Apple platform binaries keep access to it. PhoneBox
works around that by loading its own dylib into Apple-signed
`/usr/bin/perl`. That is a private framework plus a workaround for an
OS restriction, and could stop working in any update.

## Options considered

| Option | Covers | API tier | Permission |
|---|---|---|---|
| MediaRemote (directly or via a platform-binary host) | Everything, all apps | Private (Tier 4) | None |
| **Media-key events** (`NSEvent` system-defined, posted with `CGEvent`) | Play/pause, next, previous for whichever app owns media keys | Public | Accessibility |
| **CoreAudio** default output device volume and mute | Volume, mute, output device | Public | None |
| **Apple Events** to Music and Spotify | Track info, play/pause, next, seek, per app | Public (scripting dictionaries) | Automation, per target app |
| `MPNowPlayingInfoCenter` | Only the app's own playback | Public | — (not useful on the Mac side) |

## Decision

- **MVP:** volume and mute through CoreAudio; play/pause, next and previous through media-key events.
- **Phase 3:** per-app track information and control for Music and Spotify through Apple Events, with fixed scripts shipped in the app and the Automation permission requested per app on first use.
- **Not provided:** system-wide Now Playing metadata for other apps (browsers, video players). The widget shows controls without metadata for them.
- MediaRemote and any platform-binary hosting trick are not used (ADR-018, Tier 4).

## As built (Phase 3)

`MacSystemControls` in `AgentCapabilities`: CoreAudio volume on the main
element, or on channels 1–2 when the output has none (S7: Bluetooth);
mute; output choice; listeners on the default output and its volume/mute.
Media keys as system-defined key events (Accessibility). Music and
Spotify through fixed scripts (`tell application id … to playpause`,
`next track`, `previous track`); error -1743 reports the Automation
permission. See `Lab/Results/S7-Media.md`.

## Consequences

- The MVP media controls need Accessibility permission. Without it, `media.key` reports `osPermissionRequired` and the companion explains how to grant it.
- Track metadata is limited to apps with scripting support.
- Volume availability is reported per output device and checked again when the default output changes. Outputs without a settable volume (HDMI, DisplayPort, AirPlay, some USB DACs) report `unsupported`, and the widget says the device controls its own volume. There is no fallback to volume-key events.
- If Apple adds a public Now Playing API, a new adapter can replace the per-app path without protocol changes, because the capability model already reports per-app availability.

## Update 2026-12-26: System Now Playing

Track metadata now comes from the Mac's system Now Playing, the same source
as the menu bar's player, so a YouTube video in Chrome, Dia or Safari shows
in the Now Playing widget, not only Music and Spotify.

- Since macOS 15.4, MediaRemote (`MRMediaRemoteGetNowPlayingInfo`) answers only Apple's own processes. MacBridge therefore runs Apple's `/usr/bin/perl` with its bundled `now-playing.pl`, which loads `NowPlayingBridge.dylib` (in the app's Resources) and prints one JSON line: title, artist, album, playing, the player's process ID. The app itself never loads the library.
- `SystemNowPlaying` runs it at most every 5 s while a device follows `media`, with a 2 s timeout and a 4 KB output cap, and maps the process ID to the app's name.
- It's a private API. If a macOS update breaks it, MacBridge logs it once and reads Music and Spotify with AppleScript as before.
- Play, pause and skip still use the media keys, which already go to the system's current player.
- **Album cover:** a second entry point, `macbridge_now_playing_artwork`, makes a JPEG of at most 240 px (64 KB) from MediaRemote's artwork with ImageIO. The agent reads it once per song, publishes only its id (`media.artworkID`, a hash of title and album), and serves the picture with `media.artwork` when a device asks. So state updates stay small.
- **Nothing playing:** `media.state` is `playing`, `paused`, `ready` (Music or Spotify open, silent) or `closed`; the card shows Open Music when closed (`media.app.command` with `open`, if Music is installed), and dims Previous and Next when ready (design S24).

## Security and privacy

- Apple Events scripts are fixed and parameterized; no script text comes from the companion (6.7).
- Track metadata and album covers are sent only to devices with `media.control`; a cover is a re-encoded JPEG thumbnail, never the player's original data.
- The Now Playing reader starts `/usr/bin/perl` with two fixed paths inside the app bundle; nothing from a device reaches its command line, and it only reads.
