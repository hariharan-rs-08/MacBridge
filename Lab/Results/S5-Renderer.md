# S5: Renderer level 1 (agent-defined widgets)

> Now part of the MacBridgeLab package, see [`Lab/README.md`](../README.md). Commands written `mblab …` run the lab tool: `xcrun swift run --package-path Lab mblab …` from the repository root. Names were updated when the spikes were merged; the findings are as recorded.

- **Question:** Can the companion draw widgets from data-only definitions sent by the agent, with native look, accessibility and safe handling of bad or newer definitions? Which primitives belong in renderer level 1, which is costly to change once frozen? (ADR-020, docs 4.14, R-26)
- **Status:** Built and checked in the iPhone and iPad simulators, and **on a real iPhone** (2026-12-13): widgets render, controls send the expected actions. VoiceOver, largest Dynamic Type, the iPad run and the primitive review **pending**.

## What was built

| Part | Contents | Becomes in Phase 1 |
|---|---|---|
| `LabRenderer` | `WidgetCatalog`, `WidgetDefinition`, `UINode`, `DataBinding`, `ActionRef`, `ParamValue`, formats, thresholds; `CatalogLoader` (limits, per-widget decoding, validation, capability check) | `BridgeProtocol` UI models |
| `LabRendererUI` | `WidgetCard`, one view per primitive, locale formatting, threshold colours, accessibility labels/values | `CompanionRenderer` |
| `Lab/Apps/Gallery` (LabGallery) | Sample catalog, hand-written CPU widget for comparison, validation report, action log, "Mac offers Mute" switch | – |

Wire shape (as built): each node is a JSON object tagged by `type`, with its fields beside it.

```json
{ "type": "slider", "label": "Volume", "bind": { "state": "audio.volume" }, "range": [0, 100], "step": 1,
  "format": "percent", "action": { "op": "audio.setVolume", "params": { "value": "$value" } } }
```

## Results

| Check | Result |
|---|---|
| 19 unit tests (decoding, limits, fallbacks, capability warnings, round trip) | pass |
| JSON CPU widget next to the hand-written one | visually the same; only the chart's axis labels differ (formatted as percentages) |
| Gauge, line/area/bar chart, values in a grid, buttons, slider, toggle | render correctly on iPhone and iPad simulators |
| Widget needing renderer level 2, with fallback | fallback shown |
| Unknown primitive (`ring3d`) inside a valid widget | dashed placeholder; rest of the widget works; warning in the report |
| Widget nested 9 levels | rejected with the path; other widgets unaffected |
| Malformed widget (gauge without `bind`) | rejected with `missing "bind" at .widgets[7].root`; other widgets unaffected |
| Operation the Mac doesn't offer (switch off "Mac offers Mute") | control disabled, warning listed |
| Actions | logged with `$value` resolved, e.g. `audio.setVolume {value: 42}` |
| Real iPhone: media button and Mute switch send `media.key {key: "playPause"}` and `audio.setMute {muted: true/false}`; latest action shown in the bottom banner | **pass** |
| UI test (Mute flips and is logged; withdrawing `audio.setMute` disables it) on iPhone and iPad simulators | **pass** |
| VoiceOver, largest Dynamic Type, real iPad | **pending** |

## Findings for Phase 1

1. **Decode widgets one at a time.** A catalog where one widget is malformed must still show the others. `ReceivedCatalog` decodes each widget separately and keeps failures as rejected cards.
2. **Check nesting on the raw bytes before decoding.** A hostile, deeply nested document is refused before it reaches the JSON decoder (`maxRawNesting` 48); the node-depth limit (8) is checked after decoding.
3. **Unknown enum values fall back** (`format`, `kind`, `style`, `axis`, `level`) so a newer agent's additions don't reject a widget.
4. **Formatting details on the companion:** the system byte formatter writes "Zero kB" unless `spellsOutZero: false`; SwiftUI `Slider(step:)` draws a tick per step (100 ticks for a 0–100 volume), so rounding is done in code; grids of cards need top alignment.
5. **Capability check is a warning, not an error:** the widget still renders and the control is disabled, which matches ADR-020.
6. **Fast repeated taps send every change.** On the iPhone, two Mute changes landed in the same second (off, then on). For the real session, toggles and sliders should send only the latest value when changes come faster than the agent answers, and show the agent's confirmed state (the `idem` key and `state.subscribe` already allow this).
7. **Test-app clarity on a phone:** a control whose effect is off-screen looks broken. The spike now pins the latest action to the bottom of the screen; the product's widgets show their own result (pending/confirmed) next to the control.

## Primitive review (to freeze level 1)

ADR-020 listed more primitives than were built. Proposal:

| Primitive | Built | Proposal | Why |
|---|:-:|---|---|
| `stack`, `grid` | ✓ | keep | layout |
| `text`, `value`, `gauge`, `chart` (line/area/bar) | ✓ | keep | core display |
| `button`, `slider`, `toggle` | ✓ | keep | core controls |
| `list` | | **keep, design first** | process list (Phase 3), simulators (Phase 5); needs a collection binding, so it must be designed before the freeze |
| `picker` | | **keep, design first** | audio output, Shortcut choice; needs an options binding |
| `progress` | | keep | long tasks, battery (linear; `gauge` covers circular) |
| `badge` | | keep | status chips (build passed/failed) |
| `symbol` | | keep | status icons (SF Symbols only) |
| `section` | | cut | a `stack` with a headline `text` |
| `page` | | cut | pages belong to the dashboard model, not to widget nodes |
| `spacer` | | cut | `stack` spacing covers it |
| `table` | | cut | `list` rows with `value`s on a phone |
| `stepper` | | cut | `slider` with a step |
| `status`, `emptyState` | | cut as nodes | action results and empty states are shown by the renderer natively |

Result: level 1 = 14 primitives (9 built + `list`, `picker`, `progress`, `badge`, `symbol`).

## Steps for you

1. `cd Lab/Apps && xcodegen generate`, run **LabGallery** on the iPhone 17 Pro Max and the iPad.
2. Use the media buttons, slider and Mute; switch **Mac offers Mute** off and on.
3. VoiceOver on: swipe through the CPU and Media widgets; each element should read a label and a value.
4. Settings > Accessibility > Display & Text Size > Larger Text at the largest size: check nothing is cut off.
5. Rotate the iPad.
6. Reply with your decisions on the primitive table.

## Decision

Pending your review. On approval: ADR-020 and docs 4.14 are updated with the frozen list and the JSON shape, and `list`/`picker` get their collection and options bindings designed before Phase 1 promotes the renderer.
