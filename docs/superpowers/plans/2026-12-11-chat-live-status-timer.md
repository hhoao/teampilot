# Chat Live Status: Shared Spinner + Turn Clock — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the transcript's tail live status use the same block spinner as the session list, and turn the running copy into `Running · 00:07` with a once-a-second clock and a soft shimmer.

**Architecture:** `SessionLiveStatusRow` (currently stateless) becomes stateful and owns one turn clock: it records the mount time, resets only when a new turn starts after background work, and runs a 1 Hz timer only while `SessionRunningStatus` is showing. The running label is a private shimmer widget that repaints its `ShaderMask` without rebuilding the spinner. Copy comes from two new slang keys; the old `historyRunning` key is removed.

**Tech Stack:** Flutter/Dart, slang i18n (`client/lib/i18n/*.i18n.json`), `flutter_test`, existing `SessionWorkingSpinner` and `SessionBackgroundWorkMarker` widgets.

## Global Constraints

- **Never run `flutter test`.** Run tests as `cd client && dart run tool/run_tests.dart <paths>`.
- Fast inner loop is `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`.
- Edit only `client/lib/i18n/session_{en,zh}.i18n.json` for copy; regenerate with `cd client && dart run tool/generate_l10n.dart`. Never hand-edit `client/lib/l10n/*.g.dart`.
- Running copy: `Running · {duration}` / `运行中 · {duration}`. Screen-reader copy: `Running` / `运行中` (no digits).
- Duration format: `mm:ss` below one hour, `h:mm:ss` at or above one hour.
- Marker for starting/running: `SessionWorkingSpinner(size: 14, color: scheme.onSurfaceVariant)`.
- `background` keeps `SessionBackgroundWorkMarker`; `starting` keeps `Starting…`; a provisioning label still overrides everything.
- Keep `kSessionHistoryRunningFooterKey` on the row's `Padding` so existing finders keep working.
- No `print`; no new dependencies.

---

### Task 1: Elapsed-time formatter

**Files:**
- Modify: `client/lib/pages/chat/session_live_status_row.dart` (add a top-level function after `kSessionHistoryRunningFooterKey`)
- Test: `client/test/pages/chat/session_live_status_row_test.dart` (append a `group` inside `main`)

**Interfaces:**
- Consumes: nothing.
- Produces: `String formatElapsedLabel(Duration elapsed)` — `mm:ss` below one hour, `h:mm:ss` at or above, negatives clamp to `00:00`.

- [ ] **Step 1: Write the failing tests**

Append this group at the end of `main()` in `client/test/pages/chat/session_live_status_row_test.dart`, after the existing `resolveSessionLiveStatus precedence` group:

```dart
  group('formatElapsedLabel', () {
    test('formats mm:ss below an hour', () {
      expect(formatElapsedLabel(Duration.zero), '00:00');
      expect(formatElapsedLabel(const Duration(seconds: 9)), '00:09');
      expect(formatElapsedLabel(const Duration(seconds: 59)), '00:59');
      expect(formatElapsedLabel(const Duration(seconds: 60)), '01:00');
      expect(formatElapsedLabel(const Duration(seconds: 3599)), '59:59');
    });

    test('formats h:mm:ss at and above an hour', () {
      expect(formatElapsedLabel(const Duration(seconds: 3600)), '1:00:00');
      expect(formatElapsedLabel(const Duration(seconds: 3661)), '1:01:01');
    });

    test('clamps negative durations to zero', () {
      expect(formatElapsedLabel(const Duration(seconds: -5)), '00:00');
    });
  });
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/pages/chat/session_live_status_row_test.dart`

Expected: FAIL — `Error: Undefined name 'formatElapsedLabel'`.

- [ ] **Step 3: Add the formatter**

In `client/lib/pages/chat/session_live_status_row.dart`, directly after the `kSessionHistoryRunningFooterKey` constant, add:

```dart
/// `mm:ss` below an hour, `h:mm:ss` at or above one hour.
String formatElapsedLabel(Duration elapsed) {
  final total = elapsed.isNegative ? 0 : elapsed.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/pages/chat/session_live_status_row_test.dart`

Expected: PASS (the three new formatter tests and the pre-existing ones).

- [ ] **Step 5: Commit**

```bash
git add client/lib/pages/chat/session_live_status_row.dart client/test/pages/chat/session_live_status_row_test.dart
git commit -m "feat(chat): add elapsed-time label formatter for live status"
```

---

### Task 2: Stateful live-status row (shared spinner, clock, shimmer, i18n)

**Files:**
- Modify: `client/lib/i18n/session_en.i18n.json:39`
- Modify: `client/lib/i18n/session_zh.i18n.json:39`
- Modify: `client/lib/pages/chat/session_live_status_row.dart` (whole widget layer)
- Test: `client/test/pages/chat/session_live_status_row_test.dart`
- Generated: `client/lib/l10n/translations*.g.dart` (regenerated, committed)

**Interfaces:**
- Consumes: `formatElapsedLabel(Duration)` from Task 1.
- Produces: `SessionLiveStatusRow({required SessionLiveStatus status, DateTime Function()? clock, Key? key})` — `clock` is an optional test seam; production leaves it null. The widget type and the `status` parameter are unchanged, so `SessionHistoryEntry` (`client/lib/pages/chat/session_history_entry.dart:152`) needs no edit.

- [ ] **Step 1: Replace the running copy in both i18n files**

In `client/lib/i18n/session_en.i18n.json`, replace line 39:

```json
  "historyRunning": "Running…",
```

with:

```json
  "historyRunningFor": "Running · {duration}",
  "historyRunningLabel": "Running",
```

In `client/lib/i18n/session_zh.i18n.json`, replace line 39:

```json
  "historyRunning": "运行中…",
```

with:

```json
  "historyRunningFor": "运行中 · {duration}",
  "historyRunningLabel": "运行中",
```

- [ ] **Step 2: Regenerate the localization code**

Run: `cd client && dart run tool/generate_l10n.dart`

Expected: exits 0; `client/lib/l10n/translations_en.g.dart` and `client/lib/l10n/translations_zh.g.dart` now contain `historyRunningFor({required Object duration})` and `historyRunningLabel`, and no longer contain `historyRunning`.

- [ ] **Step 3: Write the failing widget tests**

Add this import at the top of `client/test/pages/chat/session_live_status_row_test.dart`, after the existing `session_live_status_row.dart` import:

```dart
import 'package:teampilot/widgets/session_working_spinner.dart';
```

Replace the running assertion in the `renders one row per status` test:

```dart
    await _pumpStatus(tester, const SessionRunningStatus());
    expect(find.byKey(kSessionHistoryRunningFooterKey), findsOneWidget);
    expect(find.text('Running…'), findsOneWidget);
```

with:

```dart
    await _pumpStatus(tester, const SessionRunningStatus());
    expect(find.byKey(kSessionHistoryRunningFooterKey), findsOneWidget);
    expect(find.text('Running · 00:00'), findsOneWidget);
```

Then append these tests inside `main()`, after the `renders one row per status` test:

```dart
  testWidgets('running uses the session list spinner and a ticking clock', (
    tester,
  ) async {
    var now = DateTime(2026, 1, 1, 12);
    await tester.pumpWidget(
      _host(
        SessionLiveStatusRow(
          status: const SessionRunningStatus(),
          clock: () => now,
        ),
      ),
    );

    expect(find.byType(SessionWorkingSpinner), findsOneWidget);
    expect(find.text('Running · 00:00'), findsOneWidget);

    now = now.add(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Running · 00:03'), findsOneWidget);
  });

  testWidgets('starting uses the session list spinner without a clock', (
    tester,
  ) async {
    await _pumpStatus(tester, const SessionStartingStatus());
    expect(find.byType(SessionWorkingSpinner), findsOneWidget);
    expect(find.text('Starting…'), findsOneWidget);
    expect(find.textContaining(RegExp(r'\d\d:\d\d')), findsNothing);
  });

  testWidgets('background keeps the breathing hourglass', (tester) async {
    await _pumpStatus(tester, const SessionBackgroundStatus(null));
    expect(find.byType(SessionBackgroundWorkMarker), findsOneWidget);
    expect(find.byIcon(Icons.hourglass_bottom_rounded), findsOneWidget);
    expect(find.byType(SessionWorkingSpinner), findsNothing);
  });

  testWidgets('shimmer is dropped when animations are disabled', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: const SessionLiveStatusRow(status: SessionRunningStatus()),
          ),
        ),
      ),
    );

    expect(find.byType(ShaderMask), findsNothing);
    expect(find.text('Running · 00:00'), findsOneWidget);
  });

  testWidgets('screen readers get the static label, never the digits', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pumpStatus(tester, const SessionRunningStatus());

    expect(find.bySemanticsLabel('Running'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'\d\d:\d\d')), findsNothing);

    handle.dispose();
  });

  testWidgets('clock stops when the row unmounts', (tester) async {
    var reads = 0;
    await tester.pumpWidget(
      _host(
        SessionLiveStatusRow(
          status: const SessionRunningStatus(),
          clock: () {
            reads++;
            return DateTime(2026, 1, 1, 12);
          },
        ),
      ),
    );
    final readsAtMount = reads;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    expect(reads, readsAtMount);
  });
```

- [ ] **Step 4: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/pages/chat/session_live_status_row_test.dart`

Expected: FAIL — the running row still shows `TpIndeterminateSpinner` and `Running…`, and `SessionLiveStatusRow` has no `clock` parameter.

- [ ] **Step 5: Rewrite the widget layer**

Replace everything in `client/lib/pages/chat/session_live_status_row.dart` from the imports through the end of the file with the code below. `resolveSessionLiveStatus` keeps its current body and doc comment verbatim; only its position in the file moves.

```dart
import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../models/session_live_status.dart';
import '../../widgets/session_working_spinner.dart';
import 'session_history_live_chrome.dart';

/// Key on the single tail live-status row (kept for existing finders).
const Key kSessionHistoryRunningFooterKey = ValueKey(
  'session-history-live-status',
);

/// `mm:ss` below an hour, `h:mm:ss` at or above one hour.
String formatElapsedLabel(Duration elapsed) {
  final total = elapsed.isNegative ? 0 : elapsed.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}

/// Resolve every live-status source into exactly one status.
///
/// Precedence (most specific first) is the whole point: callers pass raw state,
/// and the transcript renders whatever this returns — one row, never an
/// overlap of "running" plus "starting task".
SessionLiveStatus resolveSessionLiveStatus({
  required SessionHistoryLiveChrome liveChrome,
  required String? provisioningLabel,
  required String? backgroundLabel,
  required bool pendingEdit,
}) {
  final provisioning = provisioningLabel?.trim() ?? '';
  if (provisioning.isNotEmpty) {
    return SessionProvisioningStatus(provisioning);
  }
  if (pendingEdit) {
    return const SessionRunningStatus();
  }
  final background = backgroundLabel?.trim() ?? '';
  return switch (liveChrome) {
    SessionHistoryLiveChrome.background => SessionBackgroundStatus(
      background.isEmpty ? null : background,
    ),
    SessionHistoryLiveChrome.starting => const SessionStartingStatus(),
    SessionHistoryLiveChrome.running => const SessionRunningStatus(),
    SessionHistoryLiveChrome.none => const NoSessionLiveStatus(),
  };
}

/// Renders the single tail live status.
///
/// Owns the turn clock: the row only exists while a status is live (the
/// transcript drops the block for [NoSessionLiveStatus]), so mount time is the
/// turn start. The clock resets only when a new turn begins after out-of-turn
/// background work; connect, delivery retries, and remote provisioning all
/// belong to the same turn and keep it.
class SessionLiveStatusRow extends StatefulWidget {
  const SessionLiveStatusRow({required this.status, this.clock, super.key});

  final SessionLiveStatus status;

  /// Test seam for the turn clock; production reads the wall clock.
  @visibleForTesting
  final DateTime Function()? clock;

  @override
  State<SessionLiveStatusRow> createState() => _SessionLiveStatusRowState();
}

class _SessionLiveStatusRowState extends State<SessionLiveStatusRow> {
  static const Duration _tick = Duration(seconds: 1);

  late DateTime _startedAt;
  Timer? _timer;

  DateTime get _now => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _startedAt = _now;
    _syncTimer();
  }

  @override
  void didUpdateWidget(SessionLiveStatusRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final startedNewTurn =
        oldWidget.status is SessionBackgroundStatus &&
        (widget.status is SessionStartingStatus ||
            widget.status is SessionRunningStatus);
    if (startedNewTurn) _startedAt = _now;
    _syncTimer();
  }

  void _syncTimer() {
    if (widget.status is! SessionRunningStatus) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(_tick, (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final Widget? content = switch (widget.status) {
      NoSessionLiveStatus() => null,
      SessionProvisioningStatus(:final label) => _row(
        context,
        marker: _spinner(scheme),
        label: label,
      ),
      SessionBackgroundStatus(:final label) => _row(
        context,
        marker: SessionBackgroundWorkMarker(
          size: 14,
          color: scheme.onSurfaceVariant,
        ),
        label: label == null
            ? l10n.session.historyBackgroundRunning
            : '${l10n.session.historyBackgroundRunning} · $label',
      ),
      SessionStartingStatus() => _row(
        context,
        marker: _spinner(scheme),
        label: l10n.session.historyStarting,
      ),
      SessionRunningStatus() => _row(
        context,
        marker: _spinner(scheme),
        label: l10n.session.historyRunningFor(
          duration: formatElapsedLabel(_now.difference(_startedAt)),
        ),
        semanticsLabel: l10n.session.historyRunningLabel,
        shimmer: true,
      ),
    };
    return content ?? const SizedBox.shrink();
  }

  Widget _spinner(ColorScheme scheme) =>
      SessionWorkingSpinner(size: 14, color: scheme.onSurfaceVariant);

  Widget _row(
    BuildContext context, {
    required Widget marker,
    required String label,
    String? semanticsLabel,
    bool shimmer = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final style = TpTextStyles.of(context).smColored(scheme.onSurfaceVariant);
    final Widget text = shimmer
        ? _ShimmerLabel(
            text: label,
            style: style,
            base: scheme.onSurfaceVariant,
            highlight: scheme.onSurface,
          )
        : Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          );
    final row = Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        key: kSessionHistoryRunningFooterKey,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            marker,
            const SizedBox(width: 10),
            Flexible(child: text),
          ],
        ),
      ),
    );
    if (semanticsLabel == null) return row;
    // The visible text ticks every second; assistive tech gets a static label.
    return Semantics(
      container: true,
      liveRegion: true,
      label: semanticsLabel,
      child: ExcludeSemantics(child: row),
    );
  }
}

/// Sweeps a soft highlight across [text] without rebuilding the spinner.
class _ShimmerLabel extends StatefulWidget {
  const _ShimmerLabel({
    required this.text,
    required this.style,
    required this.base,
    required this.highlight,
  });

  final String text;
  final TextStyle style;
  final Color base;
  final Color highlight;

  @override
  State<_ShimmerLabel> createState() => _ShimmerLabelState();
}

class _ShimmerLabelState extends State<_ShimmerLabel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = Text(
      widget.text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: widget.style,
    );
    if (MediaQuery.disableAnimationsOf(context)) return label;
    return AnimatedBuilder(
      animation: _controller,
      child: label,
      builder: (context, child) {
        // Slide the highlight band from just left of the text to just right.
        final shift = -3.0 + _controller.value * 6.0;
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) => LinearGradient(
            begin: Alignment(shift - 1, 0),
            end: Alignment(shift + 1, 0),
            colors: [widget.base, widget.highlight, widget.base],
            stops: const [0.0, 0.5, 1.0],
          ).createShader(bounds),
          child: child,
        );
      },
    );
  }
}
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/pages/chat/session_live_status_row_test.dart`

Expected: PASS — all formatter, row, shimmer, semantics, and timer tests.

- [ ] **Step 7: Analyze**

Run: `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`

Expected: no new errors or warnings in the two changed files.

- [ ] **Step 8: Commit**

```bash
git add client/lib/i18n/session_en.i18n.json client/lib/i18n/session_zh.i18n.json client/lib/l10n client/lib/pages/chat/session_live_status_row.dart client/test/pages/chat/session_live_status_row_test.dart
git commit -m "feat(chat): share the session spinner and tick the live status clock"
```

---

### Task 3: Transcript footer assertion + delivery verification

**Files:**
- Test: `client/test/pages/chat/session_history_thread_test.dart:880`

**Interfaces:**
- Consumes: `SessionLiveStatusRow` from Task 2.
- Produces: nothing.

- [ ] **Step 1: Update the stale copy assertion**

In `client/test/pages/chat/session_history_thread_test.dart`, in the test `running footer visible when liveChrome is running`, replace:

```dart
    expect(find.text('Running…'), findsOneWidget);
```

with:

```dart
    expect(find.textContaining('Running ·'), findsOneWidget);
```

- [ ] **Step 2: Run the chat page tests**

Run: `cd client && dart run tool/run_tests.dart test/pages/chat/`

Expected: PASS. In particular, `running footer spinner ticks paint without rebuilding widgets` still passes because the 1 Hz timer does not fire within its 100 ms pumps, and the shimmer's `ShaderMask` does not add a `CustomPaint` under the footer key.

- [ ] **Step 3: Analyze**

Run: `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`

Expected: no new errors or warnings.

- [ ] **Step 4: Commit**

```bash
git add client/test/pages/chat/session_history_thread_test.dart
git commit -m "test(chat): assert the live status clock in the transcript"
```

- [ ] **Step 5: Delivery gate (full suite, background)**

The i18n regeneration touches generated slang output, so run the full suite once before delivery:

Run (background): `cd client && dart run tool/run_tests.dart`

Expected: PASS. If another run holds the suite lock, `dart run tool/test_status.dart --tail` follows it instead of queueing a duplicate.
