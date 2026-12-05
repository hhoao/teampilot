# Chat UI Performance Bench Harness

## Problem

The chat transcript has several render paths whose cost grows with content
size: streaming markdown is recompiled from the accumulated prefix, the
chain-of-thought view rebuilds its inner cards when a part changes, and the
outline rescans loaded messages. Static reading identified these as suspects
but could not show which one dominates, and capturing a DevTools profile
(`dump_live_perf` + VM service) is too heavy to run routinely.

We need a repeatable, headless way to answer: **does cost grow with size on
this path, and by how much?** The primary consumer of the result is an AI
assistant, so the report must be machine-readable and stable across runs.

## Goals

- Measure the render layer (real `SessionHistoryThread`, real
  `AiMessageView`, real markdown/tool widgets) with synthetic data.
- Cover three scenarios in v1: cold render, streaming append, tool chain
  (collapsed and expanded).
- Emit a stable JSON report as the primary artifact, plus one console line per
  scenario.
- Keep the harness reusable: adding a scenario should not require copying the
  mount/measure boilerplate.
- Never assert wall-clock time. The tool is diagnostic, not a CI gate.

## Non-goals

- GPU raster, vsync, and real frame-drop detection. `flutter_test` drives
  frames manually and does not rasterize.
- Real font metrics. `flutter_test` uses the Ahem test font; layout cost
  differs from production, but the growth trend still holds.
- The full app shell (`PerformanceScenarioApp`), cubits, seats, send flow,
  terminals. Those add noise unrelated to message rendering.
- Absolute millisecond budgets or comparisons across machines.
- CI gating. The entry test runs at a tiny default scale so an accidental full
  suite run stays fast.

## Decisions

- **Diagnostic tool, not a gate.** Output "size → cost" curves for a human or
  AI to interpret.
- **Render layer only.** Mount `SessionHistoryThread` (and the same shell for
  the chain scenario) rather than the full chat page.
- **Chain style API.** `ChatBench(tester).mount(...).measureXxx(...).finish()`
  instead of a declarative step list; fewer abstractions, still extensible.
- **JSON first.** `build/chat_ui_bench.json` is the artifact; stdout prints a
  one-line summary per scenario.

## Architecture

```
client/test/support/chat_ui_bench/
├── transcript.dart     # deterministic synthetic AiMessage builders
├── harness.dart        # MaterialApp + l10n + AiMessageTheme + view size
├── bench.dart          # ChatBench fluent API: mount / measure* / finish
├── result.dart         # BenchResult model + toJson
└── report.dart         # write JSON, print one-line summary

client/test/performance/
├── chat_ui_bench_test.dart       # three scenarios, env-driven scale
└── (framework self-test lives under test/support/chat_ui_bench/)
```

Each unit talks to the others only through data models.

| Unit | Responsibility | Depends on |
|---|---|---|
| `transcript.dart` | Build `List<AiMessage>`: user turns, long assistant markdown, tool chains, reasoning, compaction | `ai_message_core` |
| `harness.dart` | Provide the widget shell and `ExternalStoreAiThreadRuntime`; expose `liveChrome`, view size, theme | app l10n, `ai_message_ui` |
| `bench.dart` | Hold tester/runtime, run scenarios, time pumps, count rebuilds | the two above |
| `result.dart` | Immutable result types and stable JSON encoding | none |
| `report.dart` | Write JSON to disk, print summary | `dart:io` |

### Transcript builder

```dart
final t = ChatBenchTranscript(seed: 7)
  ..userTurn('refactor the parser')
  ..assistantMarkdown(chars: 5000)
  ..toolChain(tools: 50)          // mixed read/edit/grep/shell
  ..compaction(summaryChars: 800);
```

- Deterministic: fixed ids (`m0`, `p0`), fixed corpus, exact `chars` target.
- Same parameters produce byte-identical messages, so curves are comparable.
- No randomness, no real CLI output; part types and arg shapes mirror
  production.

### Harness

Mounts the real thread inside:

```dart
MaterialApp(
  localizationsDelegates: appLocalizationsDelegates,
  supportedLocales: appLocalizationsSupportedLocales,
  locale: const Locale('en'),
  theme: ThemeData(extensions: [AiMessageTheme.test(cotExpandLatestOnOpen: true)]),
  home: Scaffold(
    body: TickerMode(
      enabled: false,                 // freeze spinners; remove animation noise
      child: SizedBox(
        width: 600, height: 400,
        child: SessionHistoryThread(
          runtime: runtime,
          liveChrome: liveChrome,
          branches: const SeatBranches.empty(),
          sends: const SendState(),
        ),
      ),
    ),
  ),
)
```

- The 80 ms streaming compile throttle (`text_part_view.dart`) is gated on the
  tip message being `AiMessageStatus.incomplete`; `liveChrome: running` only
  drives `liveTurn` and, when the message ends in reasoning/tool parts,
  auto-expands the chain (`session_history_thread.dart`). The transcript marks
  only the streaming tip incomplete, so the throttle engages there while the
  cold render stays `complete`. `liveChrome: none` gives the collapsed /
  non-streaming shape.
- `TickerMode(enabled: false)` freezes the running footer spinner so it does
  not add per-frame work. `liveTurn` comes from `liveChrome`, not from tickers,
  so streaming behavior is preserved.
- Fixed `view.physicalSize = 600×400`, `devicePixelRatio = 1`, locale `en`.

## Measurement

### Timing

```dart
final sw = Stopwatch()..start();
await tester.pump(const Duration(milliseconds: 16));
sw.stop();
```

- Covers build + layout + paint recording inside `pump`.
- Does not cover GPU raster or vsync scheduling.
- `Stopwatch` measures real time; the `pump` duration only advances the fake
  clock.

### Sampling

| Phase | Purpose |
|---|---|
| warmup (discarded) | warm text layout, markdown LRU, first-frame pipeline |
| run ×3 | keep every sample in JSON; summary uses the median |

Three runs are enough to see magnitude and avoid a slow tool.

### Per-frame metrics

| Field | Source | Nature |
|---|---|---|
| `us` | `Stopwatch` | wall clock; comparable on one machine, not across |
| `builds` | `debugOnRebuildDirtyWidget` global counter | deterministic element rebuilds |
| `compiles` | new `messageContentCompiles` counter | markdown full compiles |

`builds` proves whether redundant rebuilding happens; `us` shows what it costs.
Together they separate "more rebuilds" from "each rebuild got more expensive".

`debugOnRebuildDirtyWidget` is invoked inside an assert in
`Element.rebuild`, so it works in tests (debug mode) and is restored to its
previous value in `tearDown`.

### Streaming scenario detail

The markdown throttle is an 80 ms `Timer`. With a 16 ms pump step, the real
compile fires about every fifth frame, producing a sawtooth. Per-frame data
must be preserved: averaging erases the spike that matters.

`measureStream` offers two step sizes:

- `stepMs: 16` (default): realistic frame cadence, sawtooth visible.
- `stepMs: 80`: every step triggers a compile, isolating compile cost.

Prefixes are computed by slicing the fixed corpus at even character
boundaries, so `chars` grows predictably.

### Noise control

- Fixed view size, DPR, and locale.
- `liveChrome: none` for cold render; no send transactions.
- Tickers disabled.
- Rebuild/compile counters reset before each scenario.
- No `runAsync`, so no real IO enters the measurement.

## Report

### JSON schema (`schema: "chat_ui_bench/1"`)

```json
{
  "schema": "chat_ui_bench/1",
  "generatedAt": "2026-12-04T10:12:00Z",
  "env": {
    "gitSha": "73b1db4",
    "dart": "3.8.1",
    "flutter": "3.27.0",
    "viewSize": [600, 400],
    "dpr": 1.0,
    "locale": "en",
    "font": "Ahem (flutter_test default)"
  },
  "scenarios": [
    {
      "id": "stream_append",
      "params": {
        "baseTurns": 20,
        "prefixes": 100,
        "totalChars": 5000,
        "stepMs": 16
      },
      "frames": [
        { "i": 0, "chars": 50, "us": 812, "builds": 3, "compiles": 1 }
      ],
      "summary": {
        "firstUs": 812,
        "lastUs": 15400,
        "medianUs": 4300,
        "p95Us": 12800,
        "growth": 18.9,
        "compileFrames": 20
      }
    }
  ],
  "notes": ["raster not measured", "Ahem font", "fake clock"]
}
```

Fields designed for machine reading:

- `growth` (last / first): one number answering "does cost grow with size".
  When `firstUs` is zero, emit `growth: null` rather than dividing by zero.
- `compiles`: whether the frame actually recompiled the document.
- `builds`: deterministic rebuild count.

`env.gitSha` comes from `git rev-parse --short HEAD`; if the process fails,
write `"unknown"`. `generatedAt` is UTC ISO-8601.

Cold render emits `samples` instead of `frames`:

```json
{ "id": "cold_render", "params": { "turns": 200, "repeats": 3 },
  "samples": [{ "run": 0, "us": 123456, "builds": 812 }],
  "summary": { "medianUs": 120000, "minUs": 118000, "maxUs": 130000 } }
```

Chain emits one scenario per `expanded` value (`tool_chain_collapsed`,
`tool_chain_expanded`).

### Console

One line per scenario, then the output path:

```
stream_append      frames=100 growth=18.9x median=4.3ms compiles=20
tool_chain_expanded frames=50 growth=2.1x median=9.8ms builds=41/frame
wrote build/chat_ui_bench.json
```

## Production code change

`compiles` needs one test-only counter in `tp_markdown`:

```dart
// content_compiler.dart
@visibleForTesting
int messageContentCompiles = 0;   // +1 only on a real compile (cache miss)
```

Increment it where a new `MarkdownDocument` is produced, not on a cache hit, so
the number answers "did this frame re-parse the document". This matches the
existing `messageContentCacheHits` observability and has no runtime effect.

## Scale knobs

All scenario scale comes from environment variables, read in
`chat_ui_bench_test.dart`:

| Variable | Default | Meaning |
|---|---|---|
| `BENCH_TURNS` | 2 | history turns for cold render |
| `BENCH_CHARS` | 200 | assistant markdown length |
| `BENCH_TOOLS` | 3 | tool calls in the chain |
| `BENCH_PREFIXES` | 5 | streaming steps / chain appends |
| `BENCH_REPEATS` | 3 | runs per scenario |
| `BENCH_STEP_MS` | 16 | pump step for streaming |
| `BENCH_OUT` | `build/chat_ui_bench.json` | output path |

Defaults are deliberately tiny so a full suite run stays under a second.
A real diagnostic run sets them explicitly.

### Running

```bash
cd client
BENCH_TURNS=200 BENCH_CHARS=5000 BENCH_TOOLS=50 BENCH_PREFIXES=100 \
  dart run tool/run_tests.dart test/performance/chat_ui_bench_test.dart
```

Never invoke `flutter test` directly (shared build cache). `run_tests.dart`
inherits the environment, so the knobs reach the test unchanged.

## Error handling

| Case | Behavior |
|---|---|
| Scenario throws | Write partial JSON with `"error": "..."`, then rethrow |
| `finish()` called twice | Return the first result (idempotent) |
| `measure*` before `mount` | Assert with a message naming `mount` |
| Output path missing dir | Create parent directories before writing |
| Env var unparsable | Fall back to the default and record a note in JSON |

## Framework self-test

`test/support/chat_ui_bench/bench_smoke_test.dart` runs all three scenarios at
minimum scale and asserts:

- the JSON contains every required key;
- `frames.length == prefixes`;
- `builds > 0`.

It asserts **no timing values**, so it cannot flake. Its job is to catch schema
or wiring rot when the framework changes.

## Alternatives considered

- **Declarative scenario + step list.** Clearer for many scenarios, but the
  step abstraction invites over-design before a fourth scenario exists.
- **Helper functions only.** Fastest to start, but every new scenario copies
  the mount and measurement boilerplate, which is what a framework should
  remove.
- **Full-app harness.** Closer to production, but brings cubit, seat, and
  terminal noise that obscures the render-path question.

## Risks

- Ahem font changes absolute layout cost; only trends are meaningful.
- `TickerMode(enabled: false)` is not production behavior. It removes spinner
  noise but also freezes other animations; acceptable for a diagnostic.
- Rebuild counts include the whole tree, not just the chat subtree. The
  baseline is stable per scenario, so deltas remain meaningful.
- The harness will drift if `SessionHistoryThread` gains new required
  parameters; the smoke test catches compile breaks, not semantic drift.
