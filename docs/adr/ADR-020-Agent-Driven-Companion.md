# ADR-020: Agent-Driven Companion

- **Status:** Accepted
- **Date:** 2026-12-10
- **Refines:** ADR-002 (SwiftUI companion), ADR-011 (one universal app)

## Context

MacBridge is not distributed through the App Store (ADR-015). Every iOS
build has to be signed, distributed and installed outside the store,
and builds expire. The Mac app is easy to replace with a new version.

Product decision: the iOS/iPadOS app receives only minimal changes.
Major changes and new features are delivered through the Mac agent.

## Constraints

- iOS does not allow downloading and running new native code.
- No web view panels, scripts or remote code (product principle 1; PhoneBox's `WKWebView` panel is the approach we avoid, document 11).
- Every action is still authorized by the agent (ADR-008).
- Old companion builds must keep working with newer agents for a long time.

## Options considered

| Option | For | Against |
|---|---|---|
| Fat companion: each feature coded in the iOS app | Best per-feature UX | Every feature needs an iOS release |
| Web panels served by the agent in `WKWebView` | Anything can change | Not native; script injection surface; JS bridge; accessibility and performance work |
| JavaScriptCore scripts from the agent | Flexible | Remote code; hard to secure and test |
| **Native renderer driven by declarative, data-only definitions** | New features ship with the agent; native UI and accessibility; no code from the network | Only what the primitives can express; new primitives need an iOS build |

## Decision

The companion is a stable native **renderer**. The agent owns features,
widgets, screens and dashboards and sends them as data.

### What the iOS app contains (changes rarely)

- Transport, pairing, TLS identity, connection state machine.
- The **renderer**: a fixed set of SwiftUI primitives.
- Native flows that must not be remotely defined: pairing, trusted-Mac list, "identity changed" screen, confirmation sheet with Face ID / passcode, permission explanations, diagnostics.
- An offline cache of the last catalog and dashboards per Mac.

### What the agent sends (changes with every Mac update)

- **Widget catalog:** each widget kind as a tree of primitives with bindings, default size and configuration options.
- **Dashboards and screens:** layouts, pages, presets (gap 26: dashboards are stored on the Mac, so iPhone and iPad share them).
- **Actions:** buttons bound to an `OperationID` and typed parameters.
- Text, SF Symbol names, colours from a fixed palette.

### Primitives (renderer level 1)

| Group | Primitives |
|---|---|
| Layout | `stack`, `grid`, `section`, `page`, `spacer` |
| Display | `text`, `value` (number with unit), `gauge`, `chart` (line, bar, area), `list`, `table`, `badge`, `symbol`, `progress` |
| Input | `button`, `toggle`, `slider`, `stepper`, `picker` (fixed options) |
| Feedback | `status` (inline result), `emptyState` |

Bindings reference only: metric IDs (`metric:cpu.total`), state paths
from `state.subscribe` (`state:audio.volume`), and operation calls
(`op:audio.setVolume {value: $slider}`). There is no expression
language beyond simple formatting (`percent`, `bytes`, `rate`,
`duration`) and threshold colours.

### Versioning

- `session.hello` carries the companion's `rendererLevel` and the list of primitives it supports.
- The agent sends definitions that the companion's level can render. A widget that needs a newer primitive is sent with a `fallback` (usually `text` or `value`), or marked "Update the iPhone app to use this widget".
- An unknown primitive in a definition renders as a placeholder; it never fails the whole screen.
- Catalog and dashboards carry a `catalogVersion`; the companion caches by `agentID` and version.

### What still needs an iOS build

- A new primitive or renderer level.
- A new protocol major version, transport or security change.
- New iOS permissions (camera, notifications) or OS integration (widgets on the Home Screen, Live Activities).
- Renderer bug fixes.

## Level 1, as frozen (2026-12-13)

The 14 primitives and the JSON shape are in [docs 4.14](../04-Low-Level-Design.md#414-ui-definitions).
Cut from the original list: `section` (a stack with a headline), `page`
(dashboards own pages), `spacer`, `table` (lists of values), `stepper`
(slider with a step), `status`/`emptyState` (native). The first widgets in
the product are the monitoring widgets (CPU, memory, network, disk,
battery), defined by the agent and drawn by renderer level 1.

## Level 2 (2026-12-26, from the design canvas)

Level 2 adds no primitive. Every field is optional, so level-1 JSON still
decodes, and a level-1 companion ignores the new fields and draws `root`.

- **Widget metadata:** `summary` (the Add Widget description), `symbol` (an SF Symbol for the title row), `sizes` (the sizes the widget offers; none means all) and `layouts` (a node per size; `root` stays the medium layout).
- **Options:** `options` is a list of `picker`, `toggle` or `slider` settings with a key, title, default, choices (fixed or from a state list), range and step. A placed widget saves its values in `configuration`. Before drawing, the companion replaces `$config.<key>` in binding names, text and action parameters; `stack.when` hides a stack unless an option has a given value; a threshold's `configKey` takes its bound from an option, and `below` makes a threshold match low values.
- **Long lists:** `list.showsAll` with `limit` shows the first rows and an "All N" button that opens the whole list in a sheet; `pinned` keeps one row (such as the current output) in the short list.
- **Row actions and data symbols:** `list.rowAction` makes each row's first line a button (switching the sound output); with `pinned`, the pinned row is the selected one and shows a tick. `symbol.bind` takes the symbol name from the row, `symbol.tile` draws it in a rounded tile, and `stack.whenItem` draws a stack only when a row field is true or non-empty.
- **Validation:** a size layout that fails validation is dropped with a warning and the widget keeps its other sizes; at most 20 options with identifier keys.

## Level 3 (2026-12-26, Now Playing redesign)

Level 3 adds one primitive and a few optional fields, first used by Now
Playing (design WMedia, D9Media, D11Playing). A widget that needs them sets
`minRendererLevel: 3` and keeps its level-2 card as `fallback`, so older
companions still draw something sensible.

- **`artwork`** (new): `{bind, op, placeholder, label, labelBind?, size?}`. `bind` is a state value holding a picture's id ("" for none); the companion asks `op` with `{"id"}` once per id, caches the last 8, and shows `placeholder` (an SF Symbol on a plain tile, the same size) meanwhile and when there is none. Size 32–120 pt, default 60.
- **`stack.whenState`:** `{key, equals}`; the stack is drawn only while that state value equals the value (a missing true/false counts as false).
- **`button.style`:** `glass` or `glassProminent` for icon-only buttons: 44 pt circles with Liquid Glass (a plain circle before iOS 26). A row of them shares one `GlassEffectContainer`. `button.disabled` dims a button and makes it untappable.
- **`value.style` and `value.marquee`:** a text value in a text style; `marquee` keeps it on one line and scrolls it when too long (still and truncated with Reduce Motion).
- **`toggle.iconOnly`, `symbol`, `onSymbol`:** a round 44 pt on/off button (Mute).
- **`slider.symbol`:** a symbol after the track instead of the label and value text; the label stays for VoiceOver.
- The catalog isn't tailored per level: Now Playing's `fallback` is what level-2 companions draw.

## Level 4 (2026-12-26, Battery redesign)

Optional fields for cards drawn in status colours instead of the app colour, first used by Battery (Figma WBattery). Battery sets `minRendererLevel: 4` and keeps its level-3 card as `fallback`.

- **`progress.levelBind`:** a level word (`normal`, `warning`, `critical`) from data colours the fill (green, orange, red) instead of the app colour. **`progress.barOnly`:** only the bar.
- **`value.style: display`:** a large heavy value, unit as large as the number ("51%"). **`value.style: subheadline`:** status text in the label colour. Empty styled values draw nothing.
- **`symbol.inTitleRow`:** the symbol (name from `bind`) replaces the card's own symbol at the start of the title row; **`symbol.levelBind`** colours it.
- **`badge.style`:** `chip` (a filled capsule in the level's fill colour with white text; a filled circle with only the symbol on a small card) or `banner` (a full-width filled capsule). **`badge.symbols`:** a symbol per text value. `badge.levels` (level 3) picks the colour.

## Level 5 (2026-12-26, accurate sizes)

- **`format: storage`:** disk space in Finder's units (1 GB = 1000³ bytes), as About This Mac and Finder show it. `bytes` stays for memory (1 GB = 1024³ bytes, as Activity Monitor shows it). Disk sets `minRendererLevel: 5` and keeps the same card with `bytes` as `fallback`.

## Level 6 (2026-12-26, AI cards)

- **Built-in icons:** `SymbolNode.image` names an icon built into the companion (`BundledIcon`: `brand.claude`, `brand.antigravity`, `limit.fivehour`). Logos keep their colours; glyphs take the symbol's colour. `name` stays the SF Symbol older companions (and hosts without the icon) draw. With `inTitleRow`, the logo replaces the card's title symbol. Brand logos can't come from the Mac: adding one is an iPhone update (decision log, "AI cards").
- **`SymbolNode.labelColour`:** the label colour instead of the app colour.
- **`StackNode.spread`** (horizontal): the last child hugs the trailing edge; the others take the rest of the width, aligned leading (so a stretching title keeps its width). Older companions draw the last child after the others.
- **`StackNode.centred`** (vertical): centred in the card's remaining space; its text centred, up to 3 lines (Antigravity's problem states).
- **`WidgetDefinition.image`:** a built-in logo for Add Widget and the title row, instead of `symbol`.
- **App icons:** `ArtworkNode.icon` draws an app icon as macOS does (transparent, not clipped, 20–120 pt) and reads `bind` from the list row. The Mac answers `apps.icon` (`ArtworkRequest` with a bundle ID, `Artwork` with a 96 px PNG) only for apps in `apps.launchable` or `apps.running`, to devices with one of the `apps` topic's permissions, with its own rate limit (120 in 10 s) so a list's icons don't use up the device's reads. The iPhone keeps 64 pictures (covers and icons) per session. Open Apps and Running Apps set `minRendererLevel: 6` with their rows without icons as `fallback`.
- **`ActionRef.expect`:** the state an action leads to. The companion shows it at once and drops it when the Mac's state agrees, the action fails, or 4 s pass (Now Playing's Play and Pause). Older companions ignore it and wait for the Mac.
- Claude and Antigravity set `minRendererLevel: 6`, with their level 4 cards as `fallback`. Now Playing uses `spread` without raising its level.

## Level 7 (2026-12-28, the Mac says what a button means)

The companion used to decide a button's colour, its progress text and its
failure sentence from operation IDs and English labels, so a new or
translated action needed an iPhone update. The definition now says it:

- **`ButtonNode.role`:** `standard` or `destructive` (red). An unknown role is `standard`. It sets the look only: whether an action needs confirmation still comes from the capability list.
- **`ButtonNode.progressLabel`:** shown while the Mac works on it ("Quitting…").
- **`ActionRef.failureText`:** the sentence before the Mac's reason ("Couldn’t quit {label}."); `{label}` is the row's `label` field.
- The companion's tables stay as the fallback for Mac apps before level 7. Older companions ignore the fields, so no widget raises its `minRendererLevel`.
- The confirmation sheet's words stay native: a definition must not be able to change or fake them.

## Level 8 (2026-12-29, Running Servers and Bluetooth, design V15)

Five building blocks the two widgets need, all optional fields:

- **Row details:** `ListNode.details` (`RowDetails`): tapping a row's text opens a sheet with groups of label and value lines read from the row (`DetailLine.field`, `noteField` for a line under it), then `actions` (the row's buttons, full width, 52 pt) and a note. From a card it is a sheet; inside "All N" it is pushed. It closes when the row goes, so a stopped server closes it and a restarting one (same `id`) keeps it open.
- **A row that stays while it restarts:** no new field. The Mac keeps sending the row with the same `id` for up to 15 s, marked `restarting`, and the definition shows "Restarting…" (`BadgeNode.busy`, a spinner) in place of the buttons.
- **Cards that grow:** `ListNode.growLimit` replaces `limit` where cards are as tall as their content (`EnvironmentValues.cardsGrow`, set by the app in the iPhone's 2 columns).
- **Columns:** `ListNode.columns` (1–3) lays rows side by side on a card at least 560 pt wide (iPad large); `limit` then counts lines.
- **Inside a row's text:** `ValueNode.tone` / `BadgeNode.tone` (a `Tone` word: label, secondary, normal, warning, critical) and `inline` (`InlineSymbol`: a symbol before or after the text, a second piece of text, their tone, and what VoiceOver says for it).
- Also: `ListNode.spokenField` (the row's VoiceOver sentence, with a "Details" action), `footer` (under the "All N" sheet's rows, instead of `emptyText`) and `groupField` (the sheet's rows grouped under that field's text).
- Running Servers and Bluetooth raise `minRendererLevel` to 8 and send their level 3 layout as `fallback`, so older companions keep working.

## Level 9 (2026-12-30, Claude and Antigravity usage)

Small, optional fields for the AI usage cards' new design:

- `ProgressNode.caption`: the word after the number ("34% used"); `label` is then only spoken. Older companions draw the label there.
- `ProgressNode.spoken`: words VoiceOver reads after the value ("Almost out", "Used up"), so the card shows no warning words or icons.
- `GridNode.minColumnWidth`: a narrower card gets fewer columns (Antigravity's two groups of models side by side on iPad, stacked on iPhone).
- `SymbolNode.small`: footnote size and the secondary colour, beside a short name.
- Also, with no new field: in a `spread` stack the last child keeps its own width; a level word the renderer doesn't know (the AI cards send `calm`) draws the app colour.
- Claude and Antigravity raise `minRendererLevel` to 9 and send their 2026-12-26 (level 6) card as `fallback`.

## Consequences

- Most features (new metrics, controls, developer views, automations UI) need only an agent update.
- The agent must support old companion protocol versions much longer (4.16).
- The renderer and its primitives need thorough tests and accessibility work up front, because they change rarely.
- Some UX polish is lost compared with hand-written screens; acceptable for a dashboard product.
- `CompanionDashboard` becomes `CompanionRenderer` (3.4).

## Phase 0 evidence

Spike S5 ([`Lab/Results/S5-Renderer.md`](../../Lab/Results/S5-Renderer.md)): nine primitives (`stack`, `grid`, `text`, `value`, `gauge`, `chart`, `button`, `slider`, `toggle`) render agent-style JSON natively on iPhone and iPad; a malformed or too-deep widget is refused on its own, unknown primitives become placeholders, newer widgets fall back, and controls send their actions. The proposed renderer level 1 is 14 primitives (adding `list`, `picker`, `progress`, `badge`, `symbol`) and drops `section`, `page`, `spacer`, `table`, `stepper`, `status`, `emptyState`. **The list is frozen only after the product review**; until then this ADR's level-1 table is provisional.

## Security and privacy

- Definitions are data from the pinned, mutually authenticated agent. They contain no code, script, HTML or URL.
- No primitive accepts secure text or free text that could be used to phish for passwords. Free text input is not in level 1.
- No remote images; only SF Symbol names.
- Text lengths, tree depth (8) and node count (500 per screen) are limited; oversized definitions are rejected.
- Confirmation for high-impact actions is decided by the capability descriptor (`requiresConfirmation`) and shown by the native sheet, so a definition can't remove or fake it.
- Every bound operation is still authorized by the agent on every call.
