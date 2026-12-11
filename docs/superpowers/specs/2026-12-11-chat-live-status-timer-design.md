# Chat Live Status: shared spinner + turn clock

Date: 2026-12-11
Status: Approved for planning

## Problem

The transcript's tail live status (`client/lib/pages/chat/session_live_status_row.dart`)
and the session list use two different "busy" glyphs:

| Surface | Marker | Copy |
|---|---|---|
| Chat footer, starting/running | `TpIndeterminateSpinner` (thin arc) | `Starting…` / `Running…`, static |
| Chat footer, background | `SessionBackgroundWorkMarker` (breathing hourglass) | `Background work running…` |
| Session list row | `SessionWorkingSpinner` (3×3 block wave) | — |

The footer also gives no sense of how long the turn has been running. The
reference client (`deepseek-harness`) resolves this with a single bottom line —
fixed copy plus a live elapsed clock and a text shimmer — and keeps per-tool
activity in the step rows above. We adopt that split: the footer says *still
running and for how long*; what the agent is doing stays with the reasoning and
tool rows that already exist.

## Goals

1. The footer's starting/running marker becomes `SessionWorkingSpinner`
   (`client/lib/widgets/session_working_spinner.dart:162`), size 14, colored
   `onSurfaceVariant` — visually identical to the session list row.
2. Running copy gains an elapsed clock: `Running · 00:07`, ticking once a second.
3. A soft horizontal shimmer sweeps the running label (about 1.5 s per cycle).
4. `background` keeps the breathing hourglass; `starting` keeps `Starting…`;
   a provisioning label still overrides everything.
5. Accessibility: screen readers hear a static "Running", never the ticking
   digits.

## Non-goals

- Rotating activity phrases ("thinking deeply…", "connecting the dots…").
- Deriving the footer copy from `AcpChatActivity` or from the last message part
  (tool / reasoning / text). Activity stays in the step rows.
- Porting the whale-tail icon or any per-CLI branding.
- Changing the session list row, the ACP runtime, or the transcript block cache.

## Design

### 1. Widget structure

`SessionLiveStatusRow` (`session_live_status_row.dart:44`) becomes a
`StatefulWidget`. The switch in `build` stays as-is; the state only owns the
turn clock:

- `_startedAt` set in `initState`.
- `didUpdateWidget` resets `_startedAt` only when a new turn begins after
  out-of-turn work: previous status `SessionBackgroundStatus`, next status
  `SessionStartingStatus`/`SessionRunningStatus`. Every other transition keeps
  the clock — `starting → running` includes connect time, `running → starting`
  is a delivery retry within the same turn, and `provisioning → running` is
  remote prep that belongs to the same turn.
- The timer exists only while the status is `SessionRunningStatus`.

Why the state survives: the live-status block is emitted only when the status is
not `NoSessionLiveStatus` (`session_history_thread.dart:1541`), always as the
last entry with the constant id `_kLiveStatusBlockId`. At turn end the block is
removed, so the next turn remounts it and starts a fresh clock. Within a turn,
`starting → running` changes only the block `identity`, not the widget type or
position, so the `State` (and `_startedAt`) is preserved.

### 2. Clock

- `Timer.periodic(const Duration(seconds: 1))`, started/cancelled by status
  changes and in `dispose`.
- Elapsed time is computed from `_startedAt` rather than counted ticks, so a
  missed tick does not accumulate drift. A test seam
  (`@visibleForTesting final DateTime Function()? clock`) lets widget tests
  advance time deterministically; production uses `DateTime.now`.
- `formatElapsedLabel(Duration)` — a pure top-level function in the same file:
  `mm:ss` below one hour, `h:mm:ss` at or above one hour (`00:07`, `59:59`,
  `1:00:00`). No new duration-unit strings.

### 3. i18n

`client/lib/i18n/session_{en,zh}.i18n.json`:

- add `historyRunningFor`: `Running · {duration}` / `运行中 · {duration}`
- add `historyRunningLabel`: `Running` / `运行中` (screen-reader label)
- remove `historyRunning` (its only reader is the running branch being replaced)

Regenerate with `cd client && dart run tool/generate_l10n.dart`.

### 4. Shimmer

`_ShimmerLabel` wraps the running `Text` in a `ShaderMask` with
`BlendMode.srcIn` and a three-stop `LinearGradient` (base `onSurfaceVariant` →
highlight `onSurface` → base), sliding its stops over 1.5 s with a repeating
controller. Only the mask repaints each frame; the `Text` rebuilds once per
second.

Skipped entirely when `MediaQuery.disableAnimationsOf(context)` is true — the
label then renders as a plain `Text`.

### 5. Accessibility

- The running branch wraps its ticking `Text` in `ExcludeSemantics`, and the row
  exposes `Semantics(liveRegion: true, label: historyRunningLabel)`, so the
  status is announced once on appearance and never per second.
- `starting`, `background`, and `provisioning` keep their existing plain-text
  semantics (their copy does not tick).

### 6. Tests

`client/test/pages/chat/session_live_status_row_test.dart`:

- `formatElapsedLabel`: 0 s, 9 s, 59 s, 60 s, 3599 s, 3600 s, 3661 s.
- running: `SessionWorkingSpinner` present; label reads `Running · 00:00`, and
  after pumping 3 s with an injected clock it reads `Running · 00:03`.
- starting: `SessionWorkingSpinner` + `Starting…`, no digits.
- background: `SessionBackgroundWorkMarker` + hourglass icon.
- provisioning: label rendered verbatim.
- `disableAnimations: true`: no `ShaderMask` in the tree.
- unmount: no pending timer (the test framework fails on one).

`client/test/pages/chat/session_history_thread_test.dart:880` currently asserts
`Running…`; change it to `find.textContaining('Running ·')`.

## Risks

- **Block cache.** The footer block identity stays `running` between ticks, so
  the transcript may not rebuild it; the stateful row's own timer drives the
  label, so this is by design, not a dependency on parent rebuilds.
- **Timer churn.** One 1 Hz timer exists only while a turn runs, and it updates
  a single `Text`; the spinner and shimmer animate through their own
  controllers.
- **Removing `historyRunning`** touches generated l10n; the regeneration step
  must run in the same change or the build breaks.
