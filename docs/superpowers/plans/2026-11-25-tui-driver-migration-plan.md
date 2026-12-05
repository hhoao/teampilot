# Pure-Dart TUI Driver Migration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a pure-Dart `teampilot_agent_tui` package that ports TeamPilot's full-screen TUI paste/submit/ACK behavior behind the existing `ProtocolDriver.attach(ByteChannel, ProtocolSessionContext)` seam without switching production traffic or deleting legacy code.

**Architecture:** The package owns protocol-only configuration, a host-implemented `TuiSurface`, pure grid/readiness/activity/submission logic, serialized byte writers, and a `TuiSeatChannel` that maps hook/idle/cancel/exit observations to contracts `SeatSignal`s. `TuiProtocolDriver` composes those pieces from a `ByteChannel`; a single in-memory `CompositeSeatConnector + TuiProtocolDriver + SeatRuntime` test proves the integration. No Flutter, Alacritty, PTY, SSH, app, registry, runtime, or other agent package is imported by `lib/`.

**Tech Stack:** Dart 3.8.1, `package:test`, `fake_async`, `equatable`, `meta`, `teampilot-agent-contracts`, `teampilot-agent-runtime` (tests only).

## Global Constraints

- Execution root: `/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a`.
- Create only `client/packages/teampilot-agent-tui` as product code. Do not modify `client/lib/**`, `client/pubspec.yaml`, `client/pubspec.lock`, contracts, runtime, ACP, any agent package, or the app composition root.
- Do not switch production traffic and do not delete or rewrite legacy TUI files. The legacy implementation and tests remain the behavioral reference.
- Do not change contracts. Implement the actual `ProtocolDriver.attach(ByteChannel channel, ProtocolSessionContext context)` method.
- `teampilot-agent-tui/lib/**` is pure Dart. Forbidden imports/dependencies are Flutter, `flutter_test`, `flutter_alacritty`, any PTY package, `dart:io`, dartssh2, `package:teampilot/`, `teampilot_agents_bundle`, `teampilot_agent_api`, `teampilot_agent_runtime`, and every `teampilot_agent_*` package except `teampilot_agent_contracts`.
- Production dependencies are exactly `equatable: ^2.0.5`, `meta: ^1.16.0`, and `teampilot_agent_contracts` at `../teampilot-agent-contracts`. `fake_async`, `lints`, `test`, and `teampilot_agent_runtime` are dev dependencies only.
- `TuiProtocolConfig` contains CR ACK rules, readiness, timing, paste settle, interrupt plan, and mention-popup behavior only. It contains no `AgentId`, work target, transport, SSH profile, session ID, `ByteChannel`, or event stream.
- No aliases, compatibility facades, re-export facades, fallback implementations, or no-op required ports. `TuiSeatChannel.respond` fails explicitly with `UnsupportedError` because Plan 5A does not decode TUI interactions.
- Preserve the two load-bearing delivery rules: staging may retry clear/paste until its budget is exhausted; after the needle is confirmed, `pasted` is a one-way latch and send retries may issue only CR, never another paste.
- Preserve hook authority: when `TuiCrAckConfig.hookSubmitAck` is true, only `TuiHookAcknowledged` proves submission; grid movement never proves submission in that mode.
- Preserve the post-clear paste baseline and strict `anchor.row > baseline.row` check when `pasteBaseline` is enabled.
- Preserve write-time fences, early-signal buffering, CR retry bounds, popup-dismiss spacing, paste chunking, and the production timing values from `docs/pty-fullscreen-delivery.md`.
- Every `lib/src/*.dart` file must be at most 600 lines. The 851-line legacy automation file is split by responsibility; no package file may become a replacement god file.
- Tests use only `InMemoryByteChannel`, `ScriptedTuiSurface`, controlled `Stream<TuiProtocolEvent>`, and in-memory contracts/runtime fakes. No real PTY, process, socket, SSH, Flutter binding, or widget test is allowed.
- Never invoke `flutter test` directly. Run package tests only through `cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui <paths>`.
- Each task ends with format, analyze, the named test files, and exactly one commit using the supplied command. Test success requires the runner summary `All tests passed!`, not only exit code 0.
- App analyze and the full suite run exactly once, in Task 9. Record the real command output, test count, exit codes, and Task 1–8 commit SHAs in the plan and program index.
- CI must analyze and test the new package and run its purity gate on every existing `client-verify` matrix leg.

---

## File Structure

```text
client/packages/teampilot-agent-tui/
  pubspec.yaml
  analysis_options.yaml
  lib/
    teampilot_agent_tui.dart
    src/
      tui_protocol_config.dart
      tui_surface.dart
      tui_protocol_event.dart
      tui_input_readiness.dart
      tui_automation_needle.dart
      tui_screen_probe.dart
      tui_submission_machine.dart
      tui_ack_timing.dart
      tui_reinject_guard.dart
      tui_activity_tracker.dart
      tui_input_command_queue.dart
      tui_bracketed_paste_writer.dart
      tui_delivery_outcome.dart
      tui_cr_ack.dart
      tui_paste_probe.dart
      tui_automation.dart
      tui_seat_channel.dart
      tui_protocol_driver.dart
  test/
    package_smoke_test.dart
    tui_purity_test.dart
    tui_automation_needle_test.dart
    tui_screen_probe_test.dart
    tui_input_readiness_test.dart
    tui_submission_machine_test.dart
    tui_ack_timing_test.dart
    tui_reinject_guard_test.dart
    tui_activity_tracker_test.dart
    tui_activity_tracker_presence_push_test.dart
    tui_input_command_queue_test.dart
    tui_bracketed_paste_writer_test.dart
    tui_automation_test.dart
    tui_protocol_driver_test.dart
    tui_seat_channel_test.dart
    tui_seat_channel_behavior_test.dart
    tui_seat_composition_test.dart
    support/
      scripted_tui_surface.dart
      controlled_tui_protocol_events.dart

.github/workflows/client-verify.yml                    (modify: analyze + package test)
docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md
docs/superpowers/plans/2026-11-25-tui-driver-migration-plan.md
```

Responsibilities:

- `tui_protocol_config.dart`: immutable protocol-only policy and production/test timing values.
- `tui_surface.dart`: the pure display seam (`feed`, `sync`, `painted`, `grid`) and grid interface. The host owns the actual ANSI/Alacritty implementation.
- `tui_protocol_event.dart`: typed hook/idle/cancel/exit observations entering the driver from the host binding.
- `tui_input_readiness.dart`: composer-needle matching and stable-window dwell.
- `tui_automation_needle.dart` / `tui_screen_probe.dart`: needle construction and pure cursor/bottom-zone grid probes, including CJK, soft wrap, footer padding, chrome skipping, and collapsed-paste markers.
- `tui_submission_machine.dart`: `idle → staging → pasted → awaitingAck → done|failed|aborted` with retry budgets and the one-way paste latch.
- `tui_ack_timing.dart` / `tui_reinject_guard.dart`: portable timing/retry primitives and duplicate-send guard.
- `tui_activity_tracker.dart`: visible-tail fingerprint, boot readiness, working/idle, and one-shot boot push.
- `tui_input_command_queue.dart` / `tui_bracketed_paste_writer.dart`: fenced byte-write serialization, chunked bracketed paste, Ctrl-U, CR, ESC, and interrupt plans.
- `tui_cr_ack.dart`: timed, hook-only, and anchored CR strategies.
- `tui_paste_probe.dart`: paste polling, collapsed-paste ACK, post-clear baseline, and length-dependent budgets.
- `tui_automation.dart`: focused state-machine driver composed from the pieces above.
- `tui_seat_channel.dart`: readiness gate, submission queue, signal buffer, hook authority, cancellation, completion, and exit mapping.
- `tui_protocol_driver.dart`: the actual contracts `ProtocolDriver` implementation.

---

### Task 1: Scaffold the pure package, protocol configuration, surface/event seams, and CI

**Files:**
- Create: `client/packages/teampilot-agent-tui/pubspec.yaml`
- Create: `client/packages/teampilot-agent-tui/analysis_options.yaml`
- Create: `client/packages/teampilot-agent-tui/lib/teampilot_agent_tui.dart`
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_ack_timing.dart`
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_input_readiness.dart`
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_protocol_config.dart`
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_surface.dart`
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_protocol_event.dart`
- Create: `client/packages/teampilot-agent-tui/test/support/scripted_tui_surface.dart`
- Create: `client/packages/teampilot-agent-tui/test/support/controlled_tui_protocol_events.dart`
- Create: `client/packages/teampilot-agent-tui/test/package_smoke_test.dart`
- Create: `client/packages/teampilot-agent-tui/test/tui_purity_test.dart`
- Modify: `.github/workflows/client-verify.yml:147-171`

**Interfaces:**
- Consumes: `teampilot_agent_contracts` only in later tasks; this task's library code has no contracts import yet.
- Produces:
  - `final class TuiCrAckConfig extends Equatable`
  - `enum TuiCrAckStrategy { anchorCellClears, composerMovesDown, timed }`
  - `final class TuiInputReadiness extends Equatable`
  - `final class TuiInputSurfaceWatch`
  - `bool isTuiInputSurfaceReady({required TuiInputReadiness? readiness, required String probeWindow})`
  - `final class TuiAutomationTiming extends Equatable` with `production()`, `instant()`, and `controlled()`
  - `final class TuiInterruptPlan extends Equatable`
  - `final class TuiProtocolConfig extends Equatable`
  - `abstract interface class TuiGrid`
  - `abstract interface class TuiSurface`
  - `sealed class TuiProtocolEvent`, `TuiHookAcknowledged`, `TuiIdleObserved`, `TuiTurnCancelled`, `TuiProcessExited`
  - `ScriptedTuiSurface` and `ControlledTuiProtocolEvents` test support.

- [x] **Step 1: Write the failing smoke and purity tests**

`client/packages/teampilot-agent-tui/test/package_smoke_test.dart`:

```dart
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

import 'support/controlled_tui_protocol_events.dart';
import 'support/scripted_tui_surface.dart';

void main() {
  test('protocol config carries only protocol policy and production timing', () {
    const config = TuiProtocolConfig();

    expect(config.crAckConfig.strategy, TuiCrAckStrategy.anchorCellClears);
    expect(config.crAckConfig.hookSubmitAck, isFalse);
    expect(config.crAckConfig.pasteBaseline, isFalse);
    expect(config.crAckConfig.pasteZoneBottomPad, 0);
    expect(config.readiness, TuiInputReadiness.bootFrameOnly);
    expect(config.timing.afterClear, const Duration(milliseconds: 350));
    expect(config.timing.afterPaste, const Duration(milliseconds: 700));
    expect(config.timing.pollTimeout, const Duration(seconds: 8));
    expect(config.timing.stagingMaxAttempts, 90);
    expect(config.timing.crMaxAttempts, 4);
    expect(config.timing.sendAckTimeout, const Duration(seconds: 12));
    expect(config.timing.afterPasteAck, const Duration(milliseconds: 800));
    expect(config.timing.afterDismissPopup, const Duration(milliseconds: 150));
    expect(config.pasteSettle, Duration.zero);
    expect(config.interruptPlan.steps, ['\x03']);
    expect(config.dismissMentionPopup, isFalse);
    expect(config.bootQuietAfter, const Duration(milliseconds: 500));
    expect(config.bootMaxWait, const Duration(seconds: 8));
    expect(config.idleAfter, const Duration(milliseconds: 2500));
    expect(config.readinessPollInterval, const Duration(milliseconds: 100));
  });

  test('controlled timing keeps retries bounded without production sleeps', () {
    final timing = TuiAutomationTiming.controlled();

    expect(timing.afterClear, Duration.zero);
    expect(timing.afterPaste, Duration.zero);
    expect(timing.crMaxAttempts, 2);
    expect(timing.stagingMaxAttempts, 2);
    expect(timing.pollTimeout, const Duration(milliseconds: 20));
    expect(timing.pollInterval, const Duration(milliseconds: 1));
    expect(timing.sendAckTimeout, const Duration(milliseconds: 500));
  });

  test('scripted surface feeds syncs paints and exposes a pure grid', () async {
    final surface = ScriptedTuiSurface.fromRows(['ready'], cursorRow: 0);
    final painted = surface.painted(timeout: const Duration(seconds: 1));

    surface.feed([0x1b, 0x5b, 0x32, 0x4a]);
    await surface.sync();
    surface.paint();
    await painted;

    expect(surface.fed, [
      [0x1b, 0x5b, 0x32, 0x4a],
    ]);
    expect(surface.syncCalls, 1);
    expect(surface.grid.rows, 1);
    expect(surface.grid.codepointAt(0, 0), 'r'.codeUnitAt(0));
  });

  test('controlled protocol events stay typed', () async {
    final events = ControlledTuiProtocolEvents();
    final next = events.stream.first;

    events.emit(const TuiHookAcknowledged(deliveryId: 'd1'));

    expect(await next, isA<TuiHookAcknowledged>());
    await events.close();
  });
}
```

`client/packages/teampilot-agent-tui/test/tui_purity_test.dart`:

```dart
import 'dart:io';

import 'package:test/test.dart';

void main() {
  final lib = Directory('lib');

  test('TUI library has no host, Flutter, app, registry, or runtime imports', () {
    final files = lib
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList();

    expect(files, isNotEmpty);
    final forbidden = RegExp(
      r"""(?:import|export)\s+['"](?:dart:io|package:flutter(?:/|_)|package:dartssh2|package:flutter_pty|package:flutter_alacritty|package:teampilot/|package:teampilot_agents_bundle/|package:teampilot_agent_(?!contracts/)[^/]+/|(?:\.\./){2,})""",
    );
    for (final file in files) {
      expect(
        forbidden.hasMatch(file.readAsStringSync()),
        isFalse,
        reason: '${file.path} crosses the pure-Dart TUI boundary',
      );
    }
  });

  test('pubspec keeps runtime and host adapters out of dependencies', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final production = pubspec.split('dev_dependencies:').first;

    expect(production, contains('equatable: ^2.0.5'));
    expect(production, contains('meta: ^1.16.0'));
    expect(production, contains('teampilot_agent_contracts:'));
    expect(production, isNot(contains('sdk: flutter')));
    expect(production, isNot(contains('dart:io')));
    expect(production, isNot(contains('dartssh2')));
    expect(production, isNot(contains('flutter')));
    expect(production, isNot(contains('teampilot_agent_api')));
    expect(production, isNot(contains('teampilot_agent_runtime')));
    expect(production, isNot(contains('teampilot_agents_bundle')));
    expect(pubspec, contains('fake_async: ^1.3.1'));
    expect(pubspec, contains('teampilot_agent_runtime:'));
  });

  test('protocol config contains no identity target transport or event stream', () {
    final source = File('lib/src/tui_protocol_config.dart').readAsStringSync();

    for (final forbidden in [
      'AgentId',
      'WorkTarget',
      'ExecutionTransport',
      'ByteChannel',
      'TuiProtocolEvent',
      'SSH',
    ]) {
      expect(source, isNot(contains(forbidden)));
    }
  });

  test('every TUI library file stays at or below 600 lines', () {
    final files = lib
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList();

    expect(files, isNotEmpty);
    for (final file in files) {
      expect(
        file.readAsStringSync().split('\n').length,
        lessThanOrEqualTo(600),
        reason: '${file.path} must be split by responsibility',
      );
    }
  });
}
```

- [x] **Step 2: Run the tests to verify they fail**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/package_smoke_test.dart test/tui_purity_test.dart
```

Expected: FAIL because `package:teampilot_agent_tui/teampilot_agent_tui.dart` does not exist.

- [x] **Step 3: Create package metadata**

`client/packages/teampilot-agent-tui/pubspec.yaml`:

```yaml
name: teampilot_agent_tui
description: Pure-Dart full-screen TUI protocol driver for TeamPilot agent seats.
version: 0.1.0
publish_to: none

environment:
  sdk: ^3.8.1

dependencies:
  equatable: ^2.0.5
  meta: ^1.16.0
  teampilot_agent_contracts:
    path: ../teampilot-agent-contracts

dev_dependencies:
  fake_async: ^1.3.1
  lints: ^5.0.0
  teampilot_agent_runtime:
    path: ../teampilot-agent-runtime
  test: ^1.25.0
```

`client/packages/teampilot-agent-tui/analysis_options.yaml`:

```yaml
include: package:lints/recommended.yaml

analyzer:
  errors:
    invalid_annotation_target: ignore
```

- [x] **Step 4: Implement timing, readiness, configuration, surface, and events**

`client/packages/teampilot-agent-tui/lib/src/tui_ack_timing.dart`:

```dart
import 'package:equatable/equatable.dart';

/// Settle intervals retained from the production full-screen TUI path.
abstract final class TuiInjectAckTiming {
  TuiInjectAckTiming._();

  static const afterClear = Duration(milliseconds: 350);
  static const afterPaste = Duration(milliseconds: 700);
  static const afterCr = Duration(milliseconds: 800);
  static const afterReinject = Duration(milliseconds: 500);
  static const crMaxAttempts = 4;
  static const reinjectMaxAttempts = 2;
  static const nudgeMaxAttempts = 4;
}

final class TuiAutomationTiming extends Equatable {
  const TuiAutomationTiming({
    required this.afterClear,
    required this.afterPaste,
    required this.afterCr,
    required this.afterReinject,
    required this.crMaxAttempts,
    required this.reinjectMaxAttempts,
    required this.nudgeMaxAttempts,
    required this.scanRows,
    this.pollTimeout = const Duration(seconds: 3),
    this.pollInterval = const Duration(milliseconds: 100),
    this.afterPasteAck = Duration.zero,
    this.afterDismissPopup = Duration.zero,
    this.stagingMaxAttempts = 1,
    this.stagingRetryInterval = Duration.zero,
    this.sendAckTimeout = const Duration(seconds: 12),
  });

  static const productionTiming = TuiAutomationTiming(
    afterClear: TuiInjectAckTiming.afterClear,
    afterPaste: TuiInjectAckTiming.afterPaste,
    afterCr: TuiInjectAckTiming.afterCr,
    afterReinject: TuiInjectAckTiming.afterReinject,
    crMaxAttempts: TuiInjectAckTiming.crMaxAttempts,
    reinjectMaxAttempts: TuiInjectAckTiming.reinjectMaxAttempts,
    nudgeMaxAttempts: TuiInjectAckTiming.nudgeMaxAttempts,
    scanRows: 24,
    pollTimeout: Duration(seconds: 8),
    pollInterval: Duration(milliseconds: 100),
    afterPasteAck: Duration(milliseconds: 800),
    afterDismissPopup: Duration(milliseconds: 150),
    stagingMaxAttempts: 90,
    stagingRetryInterval: Duration(seconds: 2),
    sendAckTimeout: Duration(seconds: 12),
  );

  static const instantTiming = TuiAutomationTiming(
    afterClear: Duration.zero,
    afterPaste: Duration.zero,
    afterCr: Duration.zero,
    afterReinject: Duration.zero,
    crMaxAttempts: 2,
    reinjectMaxAttempts: 1,
    nudgeMaxAttempts: 2,
    scanRows: 24,
    pollTimeout: Duration.zero,
    pollInterval: Duration.zero,
    stagingMaxAttempts: 2,
    sendAckTimeout: Duration.zero,
  );

  static const controlledTiming = TuiAutomationTiming(
    afterClear: Duration.zero,
    afterPaste: Duration.zero,
    afterCr: Duration.zero,
    afterReinject: Duration.zero,
    crMaxAttempts: 2,
    reinjectMaxAttempts: 1,
    nudgeMaxAttempts: 2,
    scanRows: 24,
    pollTimeout: Duration(milliseconds: 20),
    pollInterval: Duration(milliseconds: 1),
    stagingMaxAttempts: 2,
    sendAckTimeout: Duration(milliseconds: 500),
  );

  factory TuiAutomationTiming.production() => productionTiming;
  factory TuiAutomationTiming.instant() => instantTiming;
  factory TuiAutomationTiming.controlled() => controlledTiming;

  final Duration afterClear;
  final Duration afterPaste;
  final Duration afterCr;
  final Duration afterReinject;
  final int crMaxAttempts;
  final int reinjectMaxAttempts;
  final int nudgeMaxAttempts;
  final int scanRows;
  final Duration pollTimeout;
  final Duration pollInterval;
  final int stagingMaxAttempts;
  final Duration stagingRetryInterval;
  final Duration sendAckTimeout;
  final Duration afterPasteAck;
  final Duration afterDismissPopup;

  @override
  List<Object?> get props => [
    afterClear,
    afterPaste,
    afterCr,
    afterReinject,
    crMaxAttempts,
    reinjectMaxAttempts,
    nudgeMaxAttempts,
    scanRows,
    pollTimeout,
    pollInterval,
    stagingMaxAttempts,
    stagingRetryInterval,
    sendAckTimeout,
    afterPasteAck,
    afterDismissPopup,
  ];
}
```

`client/packages/teampilot-agent-tui/lib/src/tui_input_readiness.dart`:

```dart
import 'package:equatable/equatable.dart';

final class TuiInputReadiness extends Equatable {
  const TuiInputReadiness({
    this.readyNeedles = const [],
    this.bootGateNeedles = const [],
    this.readyDwell = Duration.zero,
  });

  static const bootFrameOnly = TuiInputReadiness();

  final List<String> readyNeedles;
  final List<String> bootGateNeedles;
  final Duration readyDwell;

  bool get waitsForSurface => readyNeedles.isNotEmpty;

  bool isReady(String probeWindow) =>
      !waitsForSurface || readyNeedles.any(probeWindow.contains);

  bool needsBootGateNudge(String probeWindow) =>
      bootGateNeedles.any(probeWindow.contains);

  @override
  List<Object?> get props => [readyNeedles, bootGateNeedles, readyDwell];
}

final class TuiInputSurfaceWatch {
  TuiInputSurfaceWatch({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  DateTime? _readySince;
  String? _stableWindow;

  bool observe({
    required TuiInputReadiness? readiness,
    required String probeWindow,
  }) {
    if (readiness == null) {
      _reset();
      return true;
    }
    if (!readiness.isReady(probeWindow)) {
      _reset();
      return false;
    }
    if (readiness.readyDwell <= Duration.zero) {
      _reset();
      return true;
    }
    if (_stableWindow != probeWindow) {
      _stableWindow = probeWindow;
      _readySince = _now();
      return false;
    }
    return _now().difference(_readySince!) >= readiness.readyDwell;
  }

  void _reset() {
    _readySince = null;
    _stableWindow = null;
  }
}

bool isTuiInputSurfaceReady({
  required TuiInputReadiness? readiness,
  required String probeWindow,
}) => readiness == null || readiness.isReady(probeWindow);
```

`client/packages/teampilot-agent-tui/lib/src/tui_protocol_config.dart`:

```dart
import 'package:equatable/equatable.dart';

import 'tui_ack_timing.dart';
import 'tui_input_readiness.dart';

enum TuiCrAckStrategy { anchorCellClears, composerMovesDown, timed }

final class TuiCrAckConfig extends Equatable {
  const TuiCrAckConfig({
    this.strategy = TuiCrAckStrategy.anchorCellClears,
    this.hookSubmitAck = false,
    this.pasteBaseline = false,
    this.pasteZoneBottomPad = 0,
  });

  const TuiCrAckConfig.productionDefault()
    : strategy = TuiCrAckStrategy.anchorCellClears,
      hookSubmitAck = false,
      pasteBaseline = false,
      pasteZoneBottomPad = 0;

  final TuiCrAckStrategy strategy;
  final bool hookSubmitAck;
  final bool pasteBaseline;
  final int pasteZoneBottomPad;

  @override
  List<Object?> get props => [
    strategy,
    hookSubmitAck,
    pasteBaseline,
    pasteZoneBottomPad,
  ];
}

final class TuiInterruptPlan extends Equatable {
  const TuiInterruptPlan({required this.steps, this.gapBetweenSteps = Duration.zero});

  final List<String> steps;
  final Duration gapBetweenSteps;

  @override
  List<Object?> get props => [steps, gapBetweenSteps];
}

final class TuiProtocolConfig extends Equatable {
  const TuiProtocolConfig({
    this.crAckConfig = const TuiCrAckConfig(),
    this.readiness = TuiInputReadiness.bootFrameOnly,
    this.timing = TuiAutomationTiming.productionTiming,
    this.pasteSettle = Duration.zero,
    this.interruptPlan = const TuiInterruptPlan(steps: ['\x03']),
    this.dismissMentionPopup = false,
    this.bootQuietAfter = const Duration(milliseconds: 500),
    this.bootMaxWait = const Duration(seconds: 8),
    this.idleAfter = const Duration(milliseconds: 2500),
    this.readinessPollInterval = const Duration(milliseconds: 100),
  });

  final TuiCrAckConfig crAckConfig;
  final TuiInputReadiness readiness;
  final TuiAutomationTiming timing;
  final Duration pasteSettle;
  final TuiInterruptPlan interruptPlan;
  final bool dismissMentionPopup;
  final Duration bootQuietAfter;
  final Duration bootMaxWait;
  final Duration idleAfter;
  final Duration readinessPollInterval;

  @override
  List<Object?> get props => [
    crAckConfig,
    readiness,
    timing,
    pasteSettle,
    interruptPlan,
    dismissMentionPopup,
    bootQuietAfter,
    bootMaxWait,
    idleAfter,
    readinessPollInterval,
  ];
}
```

`client/packages/teampilot-agent-tui/lib/src/tui_surface.dart`:

```dart
/// Pure grid view consumed by TUI probes. The host adapter owns cell storage.
abstract interface class TuiGrid {
  int get rows;
  int get columns;
  int get cursorRow;
  int codepointAt(int row, int col);
  int flagsAt(int row, int col);
}

/// Display side of one TUI byte stream.
///
/// Implementations may wrap a terminal engine, but this package never imports
/// that engine. [painted] must complete on the next paint or after [timeout].
abstract interface class TuiSurface {
  TuiGrid get grid;
  void feed(List<int> bytes);
  Future<void> sync();
  Future<void> painted({required Duration timeout});
}
```

`client/packages/teampilot-agent-tui/lib/src/tui_protocol_event.dart`:

```dart
sealed class TuiProtocolEvent {
  const TuiProtocolEvent();
}

/// Authoritative native submit-hook observation for the active delivery.
/// A non-null [deliveryId] lets the host reject stale hook observations.
final class TuiHookAcknowledged extends TuiProtocolEvent {
  const TuiHookAcknowledged({this.deliveryId, this.nativeEventId});

  final String? deliveryId;
  final String? nativeEventId;
}

/// Host-observed end of active TUI work after the input surface went quiet.
final class TuiIdleObserved extends TuiProtocolEvent {
  const TuiIdleObserved({this.deliveryId});

  final String? deliveryId;
}

/// Native cancellation observation, distinct from a local cancel request.
final class TuiTurnCancelled extends TuiProtocolEvent {
  const TuiTurnCancelled({this.deliveryId});

  final String? deliveryId;
}

/// Process exit observation. ByteChannel.exitCode remains the transport authority.
final class TuiProcessExited extends TuiProtocolEvent {
  const TuiProcessExited({this.exitCode});

  final int? exitCode;
}
```

`client/packages/teampilot-agent-tui/test/support/scripted_tui_surface.dart`:

```dart
import 'dart:async';

import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';

final class ScriptedTuiSurface implements TuiSurface {
  ScriptedTuiSurface.fromRows(List<String> lines, {int cursorRow = -1})
    : grid = _ScriptedGrid.fromRows(lines, cursorRow: cursorRow);

  ScriptedTuiSurface(this.grid);

  @override
  TuiGrid grid;

  final fed = <List<int>>[];
  int syncCalls = 0;
  Future<void> Function()? onPaint;
  Future<void> Function()? onPaintWait;
  final _paintWaiters = <Completer<void>>[];

  @override
  void feed(List<int> bytes) => fed.add(List<int>.of(bytes));

  @override
  Future<void> sync() async {
    syncCalls++;
  }

  @override
  Future<void> painted({required Duration timeout}) async {
    if (timeout <= Duration.zero) return;
    final callback = onPaintWait;
    if (callback != null) {
      await callback();
      return;
    }
    final waiter = Completer<void>();
    _paintWaiters.add(waiter);
    try {
      await waiter.future.timeout(timeout, onTimeout: () {});
    } finally {
      _paintWaiters.remove(waiter);
    }
  }

  void paint() {
    final callback = onPaint;
    if (callback != null) {
      callback();
    }
    for (final waiter in List<Completer<void>>.of(_paintWaiters)) {
      if (!waiter.isCompleted) waiter.complete();
    }
    _paintWaiters.clear();
  }

  void show(List<String> lines, {int cursorRow = -1}) {
    grid = _ScriptedGrid.fromRows(lines, cursorRow: cursorRow);
    paint();
  }
}

final class _ScriptedGrid implements TuiGrid {
  _ScriptedGrid(this.rowsData, this.flagsData, this.cursorRow);

  factory _ScriptedGrid.fromRows(List<String> lines, {int cursorRow = -1}) {
    final width = lines.fold<int>(0, (max, line) {
      var displayWidth = 0;
      for (final cp in line.runes) {
        displayWidth += cp > 0x7f ? 2 : 1;
      }
      return displayWidth > max ? displayWidth : max;
    });
    final rows = <List<int>>[];
    final flags = <List<int>>[];
    for (final line in lines) {
      final cells = List<int>.filled(width, 0x20);
      final cellFlags = List<int>.filled(width, 0);
      var col = 0;
      for (final cp in line.runes) {
        final wide = cp > 0x7f;
        if (col + (wide ? 2 : 1) > width) break;
        cells[col] = cp;
        if (wide) cellFlags[col + 1] = 1 << 5;
        col += wide ? 2 : 1;
      }
      rows.add(cells);
      flags.add(cellFlags);
    }
    return _ScriptedGrid(rows, flags, cursorRow);
  }

  final List<List<int>> rowsData;
  final List<List<int>> flagsData;

  @override
  final int cursorRow;

  @override
  int get rows => rowsData.length;

  @override
  int get columns => rowsData.isEmpty ? 0 : rowsData.first.length;

  @override
  int codepointAt(int row, int col) =>
      row < 0 || row >= rows || col < 0 || col >= columns
      ? 0
      : rowsData[row][col];

  @override
  int flagsAt(int row, int col) =>
      row < 0 || row >= rows || col < 0 || col >= columns
      ? 0
      : flagsData[row][col];
}
```

`client/packages/teampilot-agent-tui/test/support/controlled_tui_protocol_events.dart`:

```dart
import 'dart:async';

import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';

final class ControlledTuiProtocolEvents {
  final _controller = StreamController<TuiProtocolEvent>.broadcast(sync: true);

  Stream<TuiProtocolEvent> get stream => _controller.stream;

  void emit(TuiProtocolEvent event) {
    if (!_controller.isClosed) _controller.add(event);
  }

  Future<void> close() => _controller.close();
}
```

`client/packages/teampilot-agent-tui/lib/teampilot_agent_tui.dart`:

```dart
export 'src/tui_ack_timing.dart';
export 'src/tui_input_readiness.dart';
export 'src/tui_protocol_config.dart';
export 'src/tui_protocol_event.dart';
export 'src/tui_surface.dart';
```

- [x] **Step 5: Resolve, format, analyze, and run the tests**

```bash
cd client/packages/teampilot-agent-tui && dart pub get
cd client/packages/teampilot-agent-tui && dart format lib test
cd client/packages/teampilot-agent-tui && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/package_smoke_test.dart test/tui_purity_test.dart
```

Expected: `No issues found!` and `All tests passed!` with 8 tests.

- [x] **Step 6: Add CI analyze and package-test entries**

In `.github/workflows/client-verify.yml`, insert after the `Agent ACP driver analyze` step:

```yaml
      - name: Agent TUI driver analyze
        working-directory: client/packages/teampilot-agent-tui
        run: |
          dart pub get
          dart analyze
```

In the `Agent package tests` step, insert after the ACP line:

```yaml
          dart run tool/run_tests.dart --package packages/teampilot-agent-tui
```

- [x] **Step 7: Commit**

```bash
git add client/packages/teampilot-agent-tui .github/workflows/client-verify.yml
git commit -m "feat(agent-tui): scaffold pure Dart TUI driver package"
```

Expected: one commit containing only the new package and CI entries.

---

### Task 2: Port needle, pure grid probes, and readiness behavior

**Files:**
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_automation_needle.dart`
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_screen_probe.dart`
- Create: `client/packages/teampilot-agent-tui/test/tui_automation_needle_test.dart`
- Create: `client/packages/teampilot-agent-tui/test/tui_screen_probe_test.dart`
- Create: `client/packages/teampilot-agent-tui/test/tui_input_readiness_test.dart`
- Modify: `client/packages/teampilot-agent-tui/lib/teampilot_agent_tui.dart`

**Interfaces:**
- Consumes: Task 1 `TuiGrid`, `TuiCrAckStrategy`, `TuiInputReadiness`, `TuiInputSurfaceWatch`.
- Produces:
  - `abstract final class TuiAutomationNeedle` with `busTag`, `maxNeedleChars`, `collapsedPastePattern`, `forText`, `collapsedPasteNeedle`.
  - `final class TuiPromptAnchor` with `row`, `startCol`, `needle`.
  - `TuiPromptAnchor? locateTuiPromptNeedle(TuiGrid grid, String needle, {int scanRows = 8, int bottomPad = 0})`.
  - `int tuiPasteZoneComposerRow(TuiGrid grid, {int bottomPad = 0})`.
  - `TuiPromptAnchor? locateNeedleInCursorZone(TuiGrid grid, String needle)`.
  - `TuiPromptAnchor? locateCollapsedPasteInCursorZone(TuiGrid grid)`.
  - `TuiPromptAnchor? locateCollapsedTuiPasteNeedle(TuiGrid grid, {int scanRows = 8, int bottomPad = 0})`.
  - `bool isTuiPromptAtAnchor(TuiGrid grid, TuiPromptAnchor anchor)`.
  - `bool isTuiPromptSubmitted(TuiGrid grid, TuiPromptAnchor anchor, {required TuiCrAckStrategy strategy, int scanRows = 24})`.
  - `bool needleStaysInCursorZone(TuiGrid grid, String needle)`.
  - `String describeTuiProbeWindow(TuiGrid grid, {int scanRows = 8})`.
  - `const int cursorZoneWrapSlack = 4`.

- [x] **Step 1: Create the needle tests**

`client/packages/teampilot-agent-tui/test/tui_automation_needle_test.dart`:

```dart
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

void main() {
  test('forText uses bus prefix for doorbell notices', () {
    const notice =
        '[teammate-bus] You have unread teammate messages — call read_messages';
    expect(TuiAutomationNeedle.forText(notice), notice.substring(0, 40));
  });

  test('forText keeps short CJK landing text whole', () {
    const landing = '和你的队员打个招呼吧';
    expect(TuiAutomationNeedle.forText(landing), landing);
  });

  test('forText uses tail for long free-form text', () {
    final long = 'a' * 50 + 'UNIQUE_TAIL';
    expect(TuiAutomationNeedle.forText(long), endsWith('UNIQUE_TAIL'));
    expect(TuiAutomationNeedle.forText(long).length, 40);
  });

  test('forText flattens newlines so multiline paste tails can grid-ACK', () {
    const jsonTail = '''
         }
        }
      }
    }
  ]
}''';
    final needle = TuiAutomationNeedle.forText('prefix$jsonTail');
    expect(needle.contains('\n'), isFalse);
    expect(needle.contains('\r'), isFalse);
    expect(needle, contains('}'));
    expect(needle.length, lessThanOrEqualTo(TuiAutomationNeedle.maxNeedleChars));
  });

  test('collapsedPasteNeedle extracts Claude Code paste chrome', () {
    expect(
      TuiAutomationNeedle.collapsedPasteNeedle('❯ [Pasted text #3 +17 lines]'),
      '[Pasted text #3 +17 lines]',
    );
  });

  test('collapsedPasteNeedle accepts singular line', () {
    expect(
      TuiAutomationNeedle.collapsedPasteNeedle('[Pasted text #1 +1 line]'),
      '[Pasted text #1 +1 line]',
    );
  });

  test('collapsedPasteNeedle extracts opencode paste chrome', () {
    expect(
      TuiAutomationNeedle.collapsedPasteNeedle('┃  [Pasted ~152 lines] ~152 lines]'),
      '[Pasted ~152 lines]',
    );
  });

  test('collapsedPasteNeedle accepts singular line for opencode', () {
    expect(
      TuiAutomationNeedle.collapsedPasteNeedle('[Pasted ~1 line]'),
      '[Pasted ~1 line]',
    );
  });

  test('collapsedPasteNeedle extracts Codex paste chrome', () {
    expect(
      TuiAutomationNeedle.collapsedPasteNeedle('› [Pasted Content 29390 chars]'),
      '[Pasted Content 29390 chars]',
    );
  });

  test('collapsedPasteNeedle returns null when absent', () {
    expect(TuiAutomationNeedle.collapsedPasteNeedle('❯ hello world'), isNull);
  });
}
```

- [x] **Step 2: Port all 33 pure grid-probe tests without weakening assertions**

Copy the existing pure probe test and apply only the exact symbol/import migration below. The test bodies and `_FakeGrid` helpers remain unchanged.

```bash
cp client/test/services/terminal/fullscreen_input_screen_probe_test.dart client/packages/teampilot-agent-tui/test/tui_screen_probe_test.dart
python3 - <<'PY'
from pathlib import Path
p = Path('client/packages/teampilot-agent-tui/test/tui_screen_probe_test.dart')
s = p.read_text()
s = s.replace("import 'package:flutter_test/flutter_test.dart';", "import 'package:test/test.dart';")
s = s.replace("import 'package:teampilot_agent_api/teampilot_agent_api.dart';\n", '')
s = s.replace("import 'package:teampilot/services/chat/runtime/pty/fullscreen_input_screen_probe.dart';", "import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';")
s = s.replace("import 'package:teampilot/services/chat/runtime/pty/pty_automation_needle.dart';", '')
replacements = {
    'TerminalScreenGrid': 'TuiGrid',
    'FullscreenPromptAnchor': 'TuiPromptAnchor',
    'FullscreenCrAckStrategy': 'TuiCrAckStrategy',
    'PtyAutomationNeedle': 'TuiAutomationNeedle',
    'locateFullscreenPromptNeedle': 'locateTuiPromptNeedle',
    'pasteZoneComposerRow': 'tuiPasteZoneComposerRow',
    'locateCollapsedPasteNeedle': 'locateCollapsedTuiPasteNeedle',
    'isFullscreenPromptAtAnchor': 'isTuiPromptAtAnchor',
    'isFullscreenPromptSubmitted': 'isTuiPromptSubmitted',
}
for old, new in replacements.items():
    s = s.replace(old, new)
p.write_text(s)
PY
```

The migrated first test remains exactly:

```dart
test('locateNeedle finds bottommost row match', () {
  final grid = _FakeGrid.fromRows(['agent output above', '> 和你的队员打个招呼吧    ']);
  final anchor = locateTuiPromptNeedle(grid, '和你的队员打个招呼吧');
  expect(anchor, isNotNull);
  expect(anchor!.row, 1);
  expect(anchor.startCol, 2);
});
```

- [x] **Step 3: Create readiness/dwell tests without bundle or agent imports**

`client/packages/teampilot-agent-tui/test/tui_input_readiness_test.dart`:

```dart
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

void main() {
  test('boot-frame-only surfaces are ready without a dwell', () {
    final watch = TuiInputSurfaceWatch();
    expect(
      watch.observe(
        readiness: TuiInputReadiness.bootFrameOnly,
        probeWindow: '',
      ),
      isTrue,
    );
  });

  test('composer chrome is not submit-ready until dwell elapses', () {
    var now = DateTime(2026, 8, 19, 16);
    final watch = TuiInputSurfaceWatch(now: () => now);
    const readiness = TuiInputReadiness(
      readyNeedles: ['› '],
      readyDwell: Duration(seconds: 1),
    );

    expect(watch.observe(readiness: readiness, probeWindow: '› hello'), isFalse);
    now = now.add(const Duration(milliseconds: 999));
    expect(watch.observe(readiness: readiness, probeWindow: '› hello'), isFalse);
    now = now.add(const Duration(milliseconds: 1));
    expect(watch.observe(readiness: readiness, probeWindow: '› hello'), isTrue);
  });

  test('losing composer chrome restarts dwell', () {
    var now = DateTime(2026, 8, 19, 16);
    final watch = TuiInputSurfaceWatch(now: () => now);
    const readiness = TuiInputReadiness(
      readyNeedles: ['› '],
      readyDwell: Duration(seconds: 1),
    );

    watch.observe(readiness: readiness, probeWindow: '› hello');
    now = now.add(const Duration(milliseconds: 800));
    expect(
      watch.observe(
        readiness: readiness,
        probeWindow: 'Do you trust this directory?',
      ),
      isFalse,
    );
    now = now.add(const Duration(milliseconds: 200));
    expect(
      watch.observe(readiness: readiness, probeWindow: '› hello'),
      isFalse,
      reason: 'dwell must restart after the composer disappears',
    );
    now = now.add(const Duration(seconds: 1));
    expect(watch.observe(readiness: readiness, probeWindow: '› hello'), isTrue);
  });

  test('history still painting restarts dwell and later replay unreadies', () {
    var now = DateTime(2026, 8, 27, 16);
    final watch = TuiInputSurfaceWatch(now: () => now);
    const readiness = TuiInputReadiness(
      readyNeedles: ['› '],
      readyDwell: Duration(seconds: 1),
    );
    const settled = 'assistant: ok\nuser: 提交吧\ngpt-5.6 default · /tmp\n› ';

    expect(
      watch.observe(
        readiness: readiness,
        probeWindow: 'gpt-5.6 default · /tmp\n› ',
      ),
      isFalse,
    );
    now = now.add(const Duration(milliseconds: 800));
    expect(
      watch.observe(
        readiness: readiness,
        probeWindow: 'user: 提交吧\ngpt-5.6 default · /tmp\n› ',
      ),
      isFalse,
    );
    now = now.add(const Duration(milliseconds: 800));
    expect(
      watch.observe(
        readiness: readiness,
        probeWindow: 'assistant: ok\nuser: 提交吧\ngpt-5.6 default · /tmp\n› ',
      ),
      isFalse,
    );
    now = now.add(const Duration(milliseconds: 999));
    expect(watch.observe(readiness: readiness, probeWindow: settled), isFalse);
    now = now.add(const Duration(milliseconds: 1));
    expect(watch.observe(readiness: readiness, probeWindow: settled), isTrue);
    now = now.add(const Duration(milliseconds: 50));
    expect(
      watch.observe(readiness: readiness, probeWindow: 'later history\n$settled'),
      isFalse,
      reason: 'history starting after chrome was ready must unready',
    );
  });

  test('boot gate needles are detected independently of readiness', () {
    const readiness = TuiInputReadiness(
      readyNeedles: ['→ Plan, search'],
      bootGateNeedles: ['Do you trust this directory?'],
    );

    expect(readiness.isReady('→ Plan, search'), isTrue);
    expect(readiness.needsBootGateNudge('Do you trust this directory?'), isTrue);
    expect(
      isTuiInputSurfaceReady(
        readiness: readiness,
        probeWindow: 'Do you trust this directory?',
      ),
      isFalse,
    );
  });
}
```

- [x] **Step 4: Run the tests to verify they fail**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_automation_needle_test.dart test/tui_screen_probe_test.dart test/tui_input_readiness_test.dart
```

Expected: FAIL because `TuiAutomationNeedle`, `TuiPromptAnchor`, and the TUI probe functions are undefined.

- [x] **Step 5: Implement the needle**

`client/packages/teampilot-agent-tui/lib/src/tui_automation_needle.dart`:

```dart
abstract final class TuiAutomationNeedle {
  TuiAutomationNeedle._();

  static const busTag = '[teammate-bus]';
  static const maxNeedleChars = 40;
  static final collapsedPastePattern = RegExp(r'\[Pasted [^\]]+\]');

  static String forText(String text) {
    final trimmed = text.trim();
    final flat = trimmed.replaceAll(RegExp(r'[\r\n]+'), ' ');
    if (flat.startsWith(busTag)) {
      return flat.length <= maxNeedleChars
          ? flat
          : flat.substring(0, maxNeedleChars);
    }
    if (flat.length <= maxNeedleChars) return flat;
    return flat.substring(flat.length - maxNeedleChars);
  }

  static String? collapsedPasteNeedle(String haystack) =>
      collapsedPastePattern.firstMatch(haystack)?.group(0);
}
```

- [x] **Step 6: Port the pure probe implementation and remove the Alacritty adapter**

Copy the legacy pure probe through the end of `_advancePastCell`, then apply exact symbol/import changes. The dynamic `terminalScreenGrid(dynamic)` adapter and `_GridViewAdapter` are deliberately not copied because they are the Flutter/Alacritty boundary.

```bash
cp client/lib/services/chat/runtime/pty/fullscreen_input_screen_probe.dart client/packages/teampilot-agent-tui/lib/src/tui_screen_probe.dart
python3 - <<'PY'
from pathlib import Path
p = Path('client/packages/teampilot-agent-tui/lib/src/tui_screen_probe.dart')
s = p.read_text()
s = s.split("/// Wraps flutter_alacritty's grid view")[0].rstrip() + '\n'
s = s.replace("import 'package:teampilot_agent_api/teampilot_agent_api.dart';", "import 'tui_protocol_config.dart';\nimport 'tui_surface.dart';")
s = s.replace("import 'pty_automation_needle.dart';", "import 'tui_automation_needle.dart';")
s = s.replace('TerminalScreenGrid', 'TuiGrid')
s = s.replace('FullscreenPromptAnchor', 'TuiPromptAnchor')
s = s.replace('FullscreenCrAckStrategy', 'TuiCrAckStrategy')
s = s.replace('PtyAutomationNeedle', 'TuiAutomationNeedle')
s = s.replace('locateFullscreenPromptNeedle', 'locateTuiPromptNeedle')
s = s.replace('pasteZoneComposerRow', 'tuiPasteZoneComposerRow')
s = s.replace('locateCollapsedPasteNeedle', 'locateCollapsedTuiPasteNeedle')
s = s.replace('isFullscreenPromptAtAnchor', 'isTuiPromptAtAnchor')
s = s.replace('isFullscreenPromptSubmitted', 'isTuiPromptSubmitted')
s = s.replace('describeProbeWindow', 'describeTuiProbeWindow')
s = s.replace('/// Bottom-up search for [needle] in the last [scanRows] visible rows.\n///\n', '')
s = s.replace('[TerminalScreenProbeController.syncDisplayGrid]', '[TuiSurface.sync]')
p.write_text(s)
PY
```

- [x] **Step 7: Export the new pure APIs**

Replace `client/packages/teampilot-agent-tui/lib/teampilot_agent_tui.dart` with:

```dart
export 'src/tui_ack_timing.dart';
export 'src/tui_automation_needle.dart';
export 'src/tui_input_readiness.dart';
export 'src/tui_protocol_config.dart';
export 'src/tui_protocol_event.dart';
export 'src/tui_screen_probe.dart';
export 'src/tui_surface.dart';
```

- [x] **Step 8: Format, analyze, and run all three test files**

```bash
cd client/packages/teampilot-agent-tui && dart format lib test
cd client/packages/teampilot-agent-tui && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_automation_needle_test.dart test/tui_screen_probe_test.dart test/tui_input_readiness_test.dart
```

Expected: `No issues found!` and `All tests passed!` with 48 tests.

- [x] **Step 9: Commit**

```bash
git add client/packages/teampilot-agent-tui
git commit -m "feat(agent-tui): port pure needle grid and readiness probes"
```

Expected: one commit; no legacy file is modified.

---

### Task 3: Port the submission state machine, ACK retry primitive, and reinject guard

**Files:**
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_submission_machine.dart`
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_reinject_guard.dart`
- Create: `client/packages/teampilot-agent-tui/test/tui_submission_machine_test.dart`
- Create: `client/packages/teampilot-agent-tui/test/tui_ack_timing_test.dart`
- Create: `client/packages/teampilot-agent-tui/test/tui_reinject_guard_test.dart`
- Modify: `client/packages/teampilot-agent-tui/lib/src/tui_ack_timing.dart`
- Modify: `client/packages/teampilot-agent-tui/lib/teampilot_agent_tui.dart`

**Interfaces:**
- Consumes: Task 1 `TuiAutomationTiming`; Task 2 `TuiCrAckStrategy`.
- Produces:
  - `enum TuiSubmissionPhase { idle, staging, pasted, awaitingAck, done, failed, aborted }`.
  - `enum TuiSubmissionOutcome { submitted, pasteNotFound, crStuck, aborted }`.
  - `final class TuiSubmissionBudget`.
  - `final class TuiSubmission` with `TuiPromptAnchor? stagedAnchor`, `begin`, `noteStagingAttempt`, `noteStagingMiss`, `noteNeedleFound([TuiPromptAnchor? anchor])`, `noteCrIssued`, `noteCrRetry`, `noteSubmitted`, `noteAckedWhileStaging`, `noteSendExhausted`, `abort`, and the existing phase/budget getters.
  - `typedef TuiAckAttempt = ({int attempt, int maxAttempts})`.
  - `enum TuiAckPollOutcome { acked, exhausted, aborted }`.
  - `Future<TuiAckPollOutcome> tuiAckPollRetry(...)` with the same parameter types as the legacy helper.
  - `bool shouldSkipReinjectAfterCrStuck({required TuiCrAckStrategy strategy, required bool composerChromeEmpty, required bool needleStillVisible, bool needleStagedInComposer = false})`.

- [x] **Step 1: Write the submission-machine tests**

`client/packages/teampilot-agent-tui/test/tui_submission_machine_test.dart`:

```dart
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

void main() {
  var current = DateTime(2026, 9, 12, 10);
  TuiSubmission newMachine({TuiSubmissionBudget? budget}) => TuiSubmission(
    budget: budget ?? const TuiSubmissionBudget(stagingMaxAttempts: 3),
    now: () => current,
  );

  group('staging', () {
    test('starts idle and begin enters staging', () {
      final machine = newMachine();
      expect(machine.phase, TuiSubmissionPhase.idle);
      machine.begin();
      expect(machine.phase, TuiSubmissionPhase.staging);
    });

    test('staging miss stays in staging while budget remains', () {
      final machine = newMachine()..begin();
      machine.noteStagingAttempt();
      machine.noteStagingMiss();
      expect(machine.phase, TuiSubmissionPhase.staging);
      expect(machine.canRetryStaging, isTrue);
      expect(machine.stagingAttemptsRemaining, 2);
    });

    test('staging exhausts budget into pasteNotFound', () {
      final machine = newMachine()..begin();
      while (machine.canRetryStaging) {
        machine.noteStagingAttempt();
        machine.noteStagingMiss();
      }
      expect(machine.phase, TuiSubmissionPhase.failed);
      expect(machine.failedReason, TuiSubmissionOutcome.pasteNotFound);
      expect(machine.isTerminal, isTrue);
    });

    test('needle found locks pasted and never returns to staging', () {
      final machine = newMachine()..begin();
      machine.noteStagingAttempt();
      machine.noteNeedleFound();
      expect(machine.phase, TuiSubmissionPhase.pasted);
      expect(machine.lockedPasted, isTrue);
      machine.noteStagingMiss();
      expect(machine.phase, TuiSubmissionPhase.pasted);
    });

    test('hook ack while staging completes without needing the needle', () {
      final machine = newMachine()..begin();
      machine.noteAckedWhileStaging();
      expect(machine.phase, TuiSubmissionPhase.done);
    });
  });

  group('send', () {
    test('CR issues enter awaitingAck then clears to done', () {
      final machine = newMachine()..begin();
      machine.noteStagingAttempt();
      machine.noteNeedleFound();
      machine.noteCrIssued();
      expect(machine.phase, TuiSubmissionPhase.awaitingAck);
      expect(machine.lockedPasted, isTrue);
      machine.noteSubmitted();
      expect(machine.phase, TuiSubmissionPhase.done);
    });

    test('send exhaustion fails as crStuck and never re-pastes', () {
      final machine = TuiSubmission(
        budget: const TuiSubmissionBudget(
          stagingMaxAttempts: 3,
          sendMaxCrAttempts: 2,
        ),
        now: () => current,
      )..begin();
      machine.noteStagingAttempt();
      machine.noteNeedleFound();
      machine.noteCrIssued();
      expect(machine.canRetryCr, isTrue);
      machine.noteCrRetry();
      machine.noteCrRetry();
      expect(machine.canRetryCr, isFalse);
      machine.noteSendExhausted();
      expect(machine.phase, TuiSubmissionPhase.failed);
      expect(machine.failedReason, TuiSubmissionOutcome.crStuck);
    });

    test('awaitingAck expires after sendAckTimeout', () {
      final machine = TuiSubmission(
        budget: const TuiSubmissionBudget(
          stagingMaxAttempts: 3,
          sendAckTimeout: Duration(seconds: 12),
        ),
        now: () => current,
      )..begin();
      machine.noteStagingAttempt();
      machine.noteNeedleFound();
      current = DateTime(2026, 9, 12, 10);
      machine.noteCrIssued();
      expect(machine.awaitingAckExpired, isFalse);
      current = DateTime(2026, 9, 12, 10, 0, 13);
      expect(machine.awaitingAckExpired, isTrue);
    });

    test('abort mid-send ends aborted', () {
      final machine = newMachine()..begin();
      machine.noteStagingAttempt();
      machine.noteNeedleFound();
      machine.noteCrIssued();
      machine.abort();
      expect(machine.phase, TuiSubmissionPhase.aborted);
      expect(machine.isTerminal, isTrue);
    });
  });
}
```

- [x] **Step 2: Write the ACK-retry tests**

`client/packages/teampilot-agent-tui/test/tui_ack_timing_test.dart`:

```dart
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

void main() {
  test('tuiAckPollRetry succeeds when acked before retry budget', () async {
    var checks = 0;
    var retries = 0;
    final ok = await tuiAckPollRetry(
      settle: Duration.zero,
      maxAttempts: 3,
      aborted: () => false,
      isAcked: (_) {
        checks++;
        return checks >= 2;
      },
      onRetry: (_) async => retries++,
    );
    expect(ok, TuiAckPollOutcome.acked);
    expect(checks, 2);
    expect(retries, 1);
  });

  test('tuiAckPollRetry returns exhausted when budget is exhausted', () async {
    var retries = 0;
    final ok = await tuiAckPollRetry(
      settle: Duration.zero,
      maxAttempts: 2,
      aborted: () => false,
      isAcked: (_) => false,
      onRetry: (_) async => retries++,
    );
    expect(ok, TuiAckPollOutcome.exhausted);
    expect(retries, 2);
  });

  test('tuiAckPollRetry stops when aborted', () async {
    var checks = 0;
    final ok = await tuiAckPollRetry(
      settle: Duration.zero,
      maxAttempts: 5,
      aborted: () => checks >= 1,
      isAcked: (_) {
        checks++;
        return false;
      },
      onRetry: (_) async {},
    );
    expect(ok, TuiAckPollOutcome.aborted);
  });
}
```

- [x] **Step 3: Write the reinject-guard tests**

`client/packages/teampilot-agent-tui/test/tui_reinject_guard_test.dart`:

```dart
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

void main() {
  test('composerMovesDown skips only when empty, visible, and not staged', () {
    expect(
      shouldSkipReinjectAfterCrStuck(
        strategy: TuiCrAckStrategy.composerMovesDown,
        composerChromeEmpty: true,
        needleStillVisible: true,
      ),
      isTrue,
    );
  });

  test('composerMovesDown does not skip a needle still staged in composer', () {
    expect(
      shouldSkipReinjectAfterCrStuck(
        strategy: TuiCrAckStrategy.composerMovesDown,
        composerChromeEmpty: true,
        needleStillVisible: true,
        needleStagedInComposer: true,
      ),
      isFalse,
    );
  });

  for (final value in [
    (empty: false, needle: true),
    (empty: true, needle: false),
    (empty: false, needle: false),
  ]) {
    test('composerMovesDown does not skip empty=${value.empty} needle=${value.needle}', () {
      expect(
        shouldSkipReinjectAfterCrStuck(
          strategy: TuiCrAckStrategy.composerMovesDown,
          composerChromeEmpty: value.empty,
          needleStillVisible: value.needle,
        ),
        isFalse,
      );
    });
  }

  for (final strategy in [
    TuiCrAckStrategy.anchorCellClears,
    TuiCrAckStrategy.timed,
  ]) {
    test('$strategy never skips even when empty and needle is visible', () {
      expect(
        shouldSkipReinjectAfterCrStuck(
          strategy: strategy,
          composerChromeEmpty: true,
          needleStillVisible: true,
        ),
        isFalse,
      );
    });
  }
}
```

- [x] **Step 4: Run the tests to verify they fail**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_submission_machine_test.dart test/tui_ack_timing_test.dart test/tui_reinject_guard_test.dart
```

Expected: FAIL because `TuiSubmission`, `tuiAckPollRetry`, and `shouldSkipReinjectAfterCrStuck` are undefined.

- [x] **Step 5: Port the state machine with exact renames**

```bash
cp client/lib/services/chat/runtime/pty/fullscreen_pty_submission_machine.dart client/packages/teampilot-agent-tui/lib/src/tui_submission_machine.dart
python3 - <<'PY'
from pathlib import Path
p = Path('client/packages/teampilot-agent-tui/lib/src/tui_submission_machine.dart')
s = p.read_text()
for old, new in {
    'FullscreenPtySubmissionPhase': 'TuiSubmissionPhase',
    'FullscreenPtySubmissionOutcome': 'TuiSubmissionOutcome',
    'FullscreenPtySubmissionBudget': 'TuiSubmissionBudget',
    'FullscreenPtySubmission': 'TuiSubmission',
    'FullscreenPtyAutomation': 'TuiAutomation',
}.items():
    s = s.replace(old, new)
s = "import 'tui_screen_probe.dart';\n\n" + s
s = s.replace(
    '  TuiSubmissionOutcome? failedReason;',
    '  TuiSubmissionOutcome? failedReason;\n\n'
    '  /// Anchor retained across continued submissions, including awaitingAck.\n'
    '  TuiPromptAnchor? stagedAnchor;',
)
s = s.replace(
    '  void noteNeedleFound() {\n'
    '    if (_phase != TuiSubmissionPhase.staging) return;\n'
    '    _phase = TuiSubmissionPhase.pasted;\n'
    '  }',
    '  void noteNeedleFound([TuiPromptAnchor? anchor]) {\n'
    '    if (_phase != TuiSubmissionPhase.staging) return;\n'
    '    stagedAnchor = anchor;\n'
    '    _phase = TuiSubmissionPhase.pasted;\n'
    '  }',
)
s = s.replace(
    '    _awaitingAckSince = null;\n    failedReason = null;',
    '    _awaitingAckSince = null;\n    failedReason = null;\n    stagedAnchor = null;',
)
p.write_text(s)
PY
```

- [x] **Step 6: Append the ACK-retry primitive to the timing file**

Add `import 'dart:async';` as the first line of `tui_ack_timing.dart`, then append the exact legacy helper body after the `TuiAutomationTiming` class with only these renames: `PtyAckAttempt → TuiAckAttempt`, `PtyAckPollOutcome → TuiAckPollOutcome`, `ptyAckPollRetry → tuiAckPollRetry`.

The complete appended code is:

```dart
/// Zero-based attempt with inclusive [maxAttempts] cap.
typedef TuiAckAttempt = ({int attempt, int maxAttempts});

enum TuiAckPollOutcome { acked, exhausted, aborted }

Future<TuiAckPollOutcome> tuiAckPollRetry({
  required Duration settle,
  required int maxAttempts,
  required bool Function() aborted,
  required FutureOr<bool> Function(TuiAckAttempt attempt) isAcked,
  required Future<void> Function(TuiAckAttempt attempt) onRetry,
  void Function(TuiAckAttempt attempt)? onStillPending,
  void Function(TuiAckAttempt attempt)? onAcked,
}) async {
  assert(maxAttempts >= 0);
  for (var attempt = 0; attempt <= maxAttempts; attempt++) {
    if (aborted()) return TuiAckPollOutcome.aborted;
    await Future<void>.delayed(settle);
    if (aborted()) return TuiAckPollOutcome.aborted;

    final ctx = (attempt: attempt, maxAttempts: maxAttempts);
    if (await isAcked(ctx)) {
      onAcked?.call(ctx);
      return TuiAckPollOutcome.acked;
    }
    onStillPending?.call(ctx);
    if (attempt < maxAttempts) {
      await onRetry(ctx);
    }
  }
  return TuiAckPollOutcome.exhausted;
}
```

- [x] **Step 7: Port the reinject guard**

`client/packages/teampilot-agent-tui/lib/src/tui_reinject_guard.dart`:

```dart
import 'tui_protocol_config.dart';

bool shouldSkipReinjectAfterCrStuck({
  required TuiCrAckStrategy strategy,
  required bool composerChromeEmpty,
  required bool needleStillVisible,
  bool needleStagedInComposer = false,
}) {
  if (strategy != TuiCrAckStrategy.composerMovesDown) return false;
  if (needleStagedInComposer) return false;
  return composerChromeEmpty && needleStillVisible;
}
```

- [x] **Step 8: Export the new APIs**

Replace `client/packages/teampilot-agent-tui/lib/teampilot_agent_tui.dart` with:

```dart
export 'src/tui_ack_timing.dart';
export 'src/tui_automation_needle.dart';
export 'src/tui_input_readiness.dart';
export 'src/tui_protocol_config.dart';
export 'src/tui_protocol_event.dart';
export 'src/tui_reinject_guard.dart';
export 'src/tui_screen_probe.dart';
export 'src/tui_submission_machine.dart';
export 'src/tui_surface.dart';
```

- [x] **Step 9: Format, analyze, and test**

```bash
cd client/packages/teampilot-agent-tui && dart format lib test
cd client/packages/teampilot-agent-tui && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_submission_machine_test.dart test/tui_ack_timing_test.dart test/tui_reinject_guard_test.dart
```

Expected: `No issues found!` and `All tests passed!` with 19 tests.

- [x] **Step 10: Commit**

```bash
git add client/packages/teampilot-agent-tui
git commit -m "feat(agent-tui): port submission machine and ACK retry guards"
```

Expected: one commit; the pasted latch and CR-only retry invariant are covered before any I/O code is added.

---

### Task 4: Port the pure PTY activity and boot-readiness tracker

**Files:**
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_activity_tracker.dart`
- Create: `client/packages/teampilot-agent-tui/test/tui_activity_tracker_test.dart`
- Create: `client/packages/teampilot-agent-tui/test/tui_activity_tracker_presence_push_test.dart`
- Modify: `client/packages/teampilot-agent-tui/lib/teampilot_agent_tui.dart`

**Interfaces:**
- Consumes: no package types; only `dart:async` and `dart:typed_data`.
- Produces: `final class TuiActivityTracker` with the complete legacy public surface:
  - constructor options `idleAfter`, `bootQuietAfter`, `bootMaxWait`, `fingerprintTailLines`, `onBootFrameChanged`, `now`.
  - constants `defaultFingerprintTailLines`, `defaultBootMaxWait`.
  - getters `isBootFrameReady`, `bootFrameDebugSummary`, `isQuietAfterTurnPtyActivity`, `isWorking`.
  - methods `markActive`, `latchTurnQuietBaseline`, `notePtyBytes`, `noteOutput`, `reset`, `setBootFrameListener`, `disposePresencePush`, `latchBootFrameReadyForTest`.
  - static `visiblePtyFingerprintHash`.

- [x] **Step 1: Port all 29 activity tests without changing assertions**

Copy both legacy pure test files and change only imports and the class name. These tests contain no Flutter binding use; `fake_async` controls the one-shot timer clock.

```bash
cp client/test/services/team/terminal_activity_tracker_test.dart client/packages/teampilot-agent-tui/test/tui_activity_tracker_test.dart
cp client/test/services/team/terminal_activity_tracker_presence_push_test.dart client/packages/teampilot-agent-tui/test/tui_activity_tracker_presence_push_test.dart
python3 - <<'PY'
from pathlib import Path
for name in ['tui_activity_tracker_test.dart', 'tui_activity_tracker_presence_push_test.dart']:
    p = Path('client/packages/teampilot-agent-tui/test') / name
    s = p.read_text()
    s = s.replace("import 'package:flutter_test/flutter_test.dart';", "import 'package:test/test.dart';")
    s = s.replace("import 'package:teampilot/services/chat/runtime/pty/terminal_activity_tracker.dart';", "import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';")
    s = s.replace('TerminalActivityTracker', 'TuiActivityTracker')
    p.write_text(s)
PY
```

The migrated boot-quiet test remains exactly:

```dart
test('isBootFrameReady after visible output and boot quiet', () {
  final tracker = TuiActivityTracker(bootQuietAfter: bootQuiet);
  final frame = Uint8List.fromList('→ prompt\n'.codeUnits);
  final now = DateTime.now();

  tracker.reset();
  tracker.notePtyBytes(frame, now);
  expect(tracker.isBootFrameReady, isFalse);

  tracker.reset();
  tracker.notePtyBytes(frame, now.subtract(bootQuiet));
  expect(tracker.isBootFrameReady, isTrue);
});
```

- [x] **Step 2: Run the tests to verify they fail**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_activity_tracker_test.dart test/tui_activity_tracker_presence_push_test.dart
```

Expected: FAIL because `TuiActivityTracker` is undefined.

- [x] **Step 3: Port the tracker implementation**

Copy the complete legacy tracker, rename the class, and retain every hashing, dedupe, timer, reset, and rebind branch unchanged.

```bash
cp client/lib/services/chat/runtime/pty/terminal_activity_tracker.dart client/packages/teampilot-agent-tui/lib/src/tui_activity_tracker.dart
python3 - <<'PY'
from pathlib import Path
p = Path('client/packages/teampilot-agent-tui/lib/src/tui_activity_tracker.dart')
s = p.read_text().replace('TerminalActivityTracker', 'TuiActivityTracker')
s = s.replace('/// Heuristic workload signal from PTY output (FlashskyAI v1).', '/// Heuristic workload signal from TUI byte output.')
s = s.replace('One tracker lives for the whole `TerminalSession` lifetime', 'One tracker lives for the whole TUI seat lifetime')
p.write_text(s)
PY
```

- [x] **Step 4: Export the tracker**

Replace `client/packages/teampilot-agent-tui/lib/teampilot_agent_tui.dart` with:

```dart
export 'src/tui_ack_timing.dart';
export 'src/tui_activity_tracker.dart';
export 'src/tui_automation_needle.dart';
export 'src/tui_input_readiness.dart';
export 'src/tui_protocol_config.dart';
export 'src/tui_protocol_event.dart';
export 'src/tui_reinject_guard.dart';
export 'src/tui_screen_probe.dart';
export 'src/tui_submission_machine.dart';
export 'src/tui_surface.dart';
```

- [x] **Step 5: Format, analyze, and run both test files**

```bash
cd client/packages/teampilot-agent-tui && dart format lib test
cd client/packages/teampilot-agent-tui && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_activity_tracker_test.dart test/tui_activity_tracker_presence_push_test.dart
```

Expected: `No issues found!` and `All tests passed!` with 29 tests.

- [x] **Step 6: Run the purity gate**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_purity_test.dart
```

Expected: `All tests passed!` with 4 tests; `tui_activity_tracker.dart` remains at or below 600 lines.

- [x] **Step 7: Commit**

```bash
git add client/packages/teampilot-agent-tui
git commit -m "feat(agent-tui): port pure activity and boot readiness tracker"
```

Expected: one commit; all 29 legacy activity assertions remain intact.

---

### Task 5: Port fenced input queue and bracketed-paste byte writer

**Files:**
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_input_command_queue.dart`
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_bracketed_paste_writer.dart`
- Create: `client/packages/teampilot-agent-tui/test/tui_input_command_queue_test.dart`
- Create: `client/packages/teampilot-agent-tui/test/tui_bracketed_paste_writer_test.dart`
- Modify: `client/packages/teampilot-agent-tui/lib/teampilot_agent_tui.dart`

**Interfaces:**
- Consumes: contracts `ByteChannel`; Task 1 `TuiInterruptPlan`.
- Produces:
  - `final class TuiInputCommand` with `TuiInputCommand.bytes(Uint8List bytes, {required bool Function() canExecute})`.
  - `enum TuiInputCommandResult { written, dropped }`.
  - `final class TuiInputCommandQueue` with `Future<TuiInputCommandResult> enqueue(TuiInputCommand command)`.
  - `final class TuiBracketedPasteWriter` with `pasteText`, `clearStagedInput`, `submitCr`, `dismissComposerPopup`, and `writeInterrupt`.

- [x] **Step 1: Write the queue test**

`client/packages/teampilot-agent-tui/test/tui_input_command_queue_test.dart`:

```dart
import 'dart:typed_data';

import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

void main() {
  test('confirmation before queued CR execution drops that CR', () async {
    final writes = <Uint8List>[];
    var confirmed = false;
    final queue = TuiInputCommandQueue(write: writes.add);

    await queue.enqueue(
      TuiInputCommand.bytes(Uint8List.fromList('paste'.codeUnits), canExecute: () => true),
    );
    final queuedCr = queue.enqueue(
      TuiInputCommand.bytes(Uint8List.fromList([13]), canExecute: () => !confirmed),
    );
    confirmed = true;

    expect(await queuedCr, TuiInputCommandResult.dropped);
    expect(writes, [Uint8List.fromList('paste'.codeUnits)]);
  });
}
```

- [x] **Step 2: Write the bracketed-paste writer tests**

`client/packages/teampilot-agent-tui/test/tui_bracketed_paste_writer_test.dart`:

```dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

void main() {
  test('pasteText writes bracketed paste and submitCr writes standalone CR', () async {
    final channel = InMemoryByteChannel();
    final writer = TuiBracketedPasteWriter(channel);

    expect(await writer.pasteText('hello team'), TuiInputCommandResult.written);
    expect(await writer.submitCr(), TuiInputCommandResult.written);

    expect(_texts(channel), ['\x1b[200~hello team\x1b[201~', '\r']);
  });

  test('pasteText chunks large payloads without losing bytes', () async {
    final channel = InMemoryByteChannel();
    final writer = TuiBracketedPasteWriter(channel);
    final body = 'x' * (TuiBracketedPasteWriter.ptyWriteChunkChars + 50);

    await writer.pasteText(body);

    expect(channel.written.length, greaterThan(1));
    expect(_texts(channel).first, startsWith('\x1b[200~'));
    expect(_texts(channel).last, endsWith('\x1b[201~'));
    expect(_texts(channel).join(), '\x1b[200~$body\x1b[201~');
  });

  test('pasteText never splits a non-BMP rune across chunks', () async {
    final channel = InMemoryByteChannel();
    final writer = TuiBracketedPasteWriter(channel);
    final body = '😀' * (TuiBracketedPasteWriter.ptyWriteChunkChars + 50);

    await writer.pasteText(body);

    expect(channel.written.length, greaterThan(1));
    expect(_texts(channel).join(), '\x1b[200~$body\x1b[201~');
    expect(_texts(channel).join(), isNot(contains('\uFFFD')));
  });

  test('confirmation during staged clear fences every later Ctrl-U', () async {
    final channel = InMemoryByteChannel();
    var confirmed = false;
    final writer = TuiBracketedPasteWriter(channel, onWrite: (_) {
      confirmed = true;
    });

    await writer.clearStagedInput(canExecute: () => !confirmed, killLines: 3);

    expect(_texts(channel), ['\x15']);
  });

  test('confirmation before queued staged clear drops every Ctrl-U', () async {
    final channel = InMemoryByteChannel();
    var confirmed = true;
    final writer = TuiBracketedPasteWriter(channel);

    await writer.clearStagedInput(canExecute: () => !confirmed, killLines: 3);

    expect(channel.written, isEmpty);
  });

  test('confirmation before queued CR drops it', () async {
    final channel = InMemoryByteChannel();
    final writer = TuiBracketedPasteWriter(channel);
    var confirmed = false;

    expect(await writer.submitCr(canExecute: () => true), TuiInputCommandResult.written);
    final queued = writer.submitCr(canExecute: () => !confirmed);
    confirmed = true;

    expect(await queued, TuiInputCommandResult.dropped);
    expect(_texts(channel), ['\r']);
  });

  test('interrupt plan writes steps in order with the configured gap', () async {
    final channel = InMemoryByteChannel();
    final writer = TuiBracketedPasteWriter(channel);
    final stopwatch = Stopwatch()..start();

    await writer.writeInterrupt(
      const TuiInterruptPlan(
        steps: ['\x1b', '\x03'],
        gapBetweenSteps: Duration(milliseconds: 20),
      ),
    );
    stopwatch.stop();

    expect(_texts(channel), ['\x1b', '\x03']);
    expect(stopwatch.elapsedMilliseconds, greaterThanOrEqualTo(20));
  });
}

List<String> _texts(InMemoryByteChannel channel) =>
    channel.written.map((bytes) => utf8.decode(bytes)).toList();
```

- [x] **Step 3: Run the tests to verify they fail**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_input_command_queue_test.dart test/tui_bracketed_paste_writer_test.dart
```

Expected: FAIL because `TuiInputCommandQueue` and `TuiBracketedPasteWriter` are undefined.

- [x] **Step 4: Implement the fenced byte queue**

`client/packages/teampilot-agent-tui/lib/src/tui_input_command_queue.dart`:

```dart
import 'dart:typed_data';

final class TuiInputCommand {
  const TuiInputCommand.bytes(this.bytes, {required this.canExecute});

  final Uint8List bytes;
  final bool Function() canExecute;
}

enum TuiInputCommandResult { written, dropped }

final class TuiInputCommandQueue {
  TuiInputCommandQueue({required void Function(Uint8List bytes) write})
    : _write = write;

  final void Function(Uint8List bytes) _write;
  Future<void> _tail = Future<void>.value();

  Future<TuiInputCommandResult> enqueue(TuiInputCommand command) {
    final next = _tail.then((_) {
      if (!command.canExecute()) return TuiInputCommandResult.dropped;
      _write(command.bytes);
      return TuiInputCommandResult.written;
    });
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }
}
```

- [x] **Step 5: Implement the bracketed-paste writer**

`client/packages/teampilot-agent-tui/lib/src/tui_bracketed_paste_writer.dart`:

```dart
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'tui_input_command_queue.dart';
import 'tui_protocol_config.dart';

final class TuiBracketedPasteWriter {
  TuiBracketedPasteWriter(
    ByteChannel channel, {
    void Function(Uint8List bytes)? onWrite,
  }) : _commands = TuiInputCommandQueue(
         write: (bytes) {
           onWrite?.call(bytes);
           channel.write(bytes);
         },
       );

  final TuiInputCommandQueue _commands;
  Future<void> _tail = Future<void>.value();

  static const ptyWriteChunkChars = 1024;

  Future<TuiInputCommandResult> pasteText(
    String text, {
    bool Function()? canExecute,
  }) => _serialize(
    () => _writeChunked('\x1b[200~$text\x1b[201~', canExecute: canExecute),
  );

  Future<void> clearStagedInput({
    int killLines = 3,
    bool Function()? canExecute,
  }) => _serialize(() async {
    final fence = canExecute ?? _always;
    for (var i = 0; i < killLines; i++) {
      final result = await _enqueue('\x15', canExecute: fence);
      if (result == TuiInputCommandResult.dropped) return;
      if (i < killLines - 1) {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
    }
  });

  Future<TuiInputCommandResult> submitCr({bool Function()? canExecute}) =>
      _serialize(() => _enqueue('\r', canExecute: canExecute));

  Future<TuiInputCommandResult> dismissComposerPopup({
    bool Function()? canExecute,
  }) => _serialize(() => _enqueue('\x1b', canExecute: canExecute));

  Future<void> writeInterrupt(
    TuiInterruptPlan plan, {
    bool Function()? canExecute,
  }) => _serialize(() async {
    final fence = canExecute ?? _always;
    for (var i = 0; i < plan.steps.length; i++) {
      final result = await _enqueue(plan.steps[i], canExecute: fence);
      if (result == TuiInputCommandResult.dropped) return;
      if (i < plan.steps.length - 1 && plan.gapBetweenSteps > Duration.zero) {
        await Future<void>.delayed(plan.gapBetweenSteps);
      }
    }
  });

  Future<TuiInputCommandResult> _writeChunked(
    String text, {
    bool Function()? canExecute,
  }) async {
    final fence = canExecute ?? _always;
    final runes = text.runes.toList(growable: false);
    if (runes.length <= ptyWriteChunkChars) {
      return _enqueue(text, canExecute: fence);
    }
    for (var i = 0; i < runes.length; i += ptyWriteChunkChars) {
      final end = math.min(i + ptyWriteChunkChars, runes.length);
      final result = await _enqueue(
        String.fromCharCodes(runes.sublist(i, end)),
        canExecute: fence,
      );
      if (result == TuiInputCommandResult.dropped) return result;
    }
    return TuiInputCommandResult.written;
  }

  Future<TuiInputCommandResult> _enqueue(
    String text, {
    required bool Function() canExecute,
  }) => _commands.enqueue(
    TuiInputCommand.bytes(utf8.encode(text), canExecute: canExecute),
  );

  Future<T> _serialize<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }
}

bool _always() => true;
```

- [x] **Step 6: Export the writer APIs**

Replace `client/packages/teampilot-agent-tui/lib/teampilot_agent_tui.dart` with:

```dart
export 'src/tui_ack_timing.dart';
export 'src/tui_activity_tracker.dart';
export 'src/tui_automation_needle.dart';
export 'src/tui_bracketed_paste_writer.dart';
export 'src/tui_input_command_queue.dart';
export 'src/tui_input_readiness.dart';
export 'src/tui_protocol_config.dart';
export 'src/tui_protocol_event.dart';
export 'src/tui_reinject_guard.dart';
export 'src/tui_screen_probe.dart';
export 'src/tui_submission_machine.dart';
export 'src/tui_surface.dart';
```

- [x] **Step 7: Format, analyze, and test**

```bash
cd client/packages/teampilot-agent-tui && dart format lib test
cd client/packages/teampilot-agent-tui && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_input_command_queue_test.dart test/tui_bracketed_paste_writer_test.dart
```

Expected: `No issues found!` and `All tests passed!` with 7 tests.

- [x] **Step 8: Commit**

```bash
git add client/packages/teampilot-agent-tui
git commit -m "feat(agent-tui): add fenced bracketed paste byte writer"
```

Expected: one commit; byte writes are serialized and fenced at execution time.

---

### Task 6: Split and port paste probing, CR ACK, and automation orchestration

**Files:**
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_delivery_outcome.dart`
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_paste_probe.dart`
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_cr_ack.dart`
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_automation.dart`
- Create: `client/packages/teampilot-agent-tui/test/tui_automation_test.dart`
- Modify: `client/packages/teampilot-agent-tui/lib/teampilot_agent_tui.dart`

**Interfaces:**
- Consumes: Task 1 `TuiProtocolConfig`, `TuiAutomationTiming`, `TuiCrAckConfig`; Task 2 `TuiSurface`, `TuiPromptAnchor`, pure probes; Task 3 `TuiSubmission`, `TuiSubmissionBudget`; Task 5 `TuiBracketedPasteWriter`.
- Produces:
  - `enum TuiDeliveryOutcome { submitted, pasteNotFound, crStuck, aborted }`.
  - `final class TuiPasteProbe` with `probeScanRows`, `locatePasteAck`, `pollForNeedle`, `captureBaseline`, `extraSettleForLength`, `pastePollBudget`.
  - `final class TuiCrAckRunner` constructed with `TuiSurface`, `TuiBracketedPasteWriter`, `TuiProtocolConfig`, and the active `TuiSubmission`; `Future<TuiDeliveryOutcome> run(TuiPromptAnchor anchor)` consumes `noteCrRetry()`, `canRetryCr`, and `awaitingAckExpired` while preserving the legacy total CR counts (hook mode: `crMaxAttempts`; anchored mode: initial CR plus `crMaxAttempts` retries).
  - `final class TuiAutomation` with `TuiSubmissionBudget get submissionBudget`, `Future<TuiDeliveryOutcome> deliverPasteAndSubmit(String text)`, `Future<TuiDeliveryOutcome> continueSubmission(TuiSubmission machine, String text)`, and `bool isTextVisible(String text)`.

- [x] **Step 1: Write the automation behavior tests**

`client/packages/teampilot-agent-tui/test/tui_automation_test.dart`:

```dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

import 'support/scripted_tui_surface.dart';

void main() {
  test('timed delivery writes one bracketed paste and one CR', () async {
    final h = _Harness(
      rows: ['> hello'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.instantTiming,
        crAckConfig: TuiCrAckConfig(strategy: TuiCrAckStrategy.timed),
      ),
    );

    expect(await h.automation.deliverPasteAndSubmit('hello'), TuiDeliveryOutcome.submitted);
    expect(h.pasteCount, 1);
    expect(h.crCount, 1);
  });

  test('staging retries clear and paste until the needle appears', () async {
    final h = _Harness(rows: ['> ']);
    var pasteWrites = 0;
    h.onWrite = (bytes) {
      if (_text(bytes).startsWith('\x1b[200~')) {
        pasteWrites++;
        if (pasteWrites == 2) h.surface.show(['> hello']);
      }
    };

    expect(await h.automation.deliverPasteAndSubmit('hello'), TuiDeliveryOutcome.submitted);
    expect(h.pasteCount, 2);
    expect(h.clearCount, 6);
  });

  test('staging budget exhaustion returns pasteNotFound', () async {
    final h = _Harness(rows: ['> ']);

    expect(
      await h.automation.deliverPasteAndSubmit('never lands'),
      TuiDeliveryOutcome.pasteNotFound,
    );
    expect(h.pasteCount, 2);
    expect(h.crCount, 0);
  });

  test('collapsed paste chrome ACKs a hidden long body', () async {
    final h = _Harness(rows: ['❯ [Pasted text #3 +17 lines]']);

    expect(
      await h.automation.deliverPasteAndSubmit('long\n${'x' * 5000}\nbody'),
      TuiDeliveryOutcome.submitted,
    );
    expect(h.crCount, 1);
  });

  test('pasted latch sends CR only and never re-pastes', () async {
    final h = _Harness(
      rows: ['> hello'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.instantTiming,
        crAckConfig: TuiCrAckConfig(strategy: TuiCrAckStrategy.timed),
      ),
    );
    final machine = TuiSubmission(
      budget: h.automation.submissionBudget,
    )..begin();
    machine.noteNeedleFound();

    expect(
      await h.automation.continueSubmission(machine, 'hello'),
      TuiDeliveryOutcome.submitted,
    );
    expect(h.pasteCount, 0);
    expect(h.clearCount, 0);
    expect(h.crCount, 1);
  });

  test('hook-only mode ignores a grid that says submitted', () async {
    final h = _Harness(
      rows: ['> hello'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.instantTiming,
        crAckConfig: TuiCrAckConfig(
          strategy: TuiCrAckStrategy.composerMovesDown,
          hookSubmitAck: true,
        ),
      ),
    );

    expect(
      await h.automation.deliverPasteAndSubmit('hello'),
      TuiDeliveryOutcome.crStuck,
    );
    expect(h.crCount, 1);
  });

  test('timed strategy never overrides authoritative hook ACK', () async {
    final h = _Harness(
      rows: ['> hello'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.instantTiming,
        crAckConfig: TuiCrAckConfig(
          strategy: TuiCrAckStrategy.timed,
          hookSubmitAck: true,
        ),
      ),
    );

    expect(
      await h.automation.deliverPasteAndSubmit('hello'),
      TuiDeliveryOutcome.crStuck,
    );
    expect(h.crCount, 1);
  });

  test('hook confirmation after the first CR prevents every later CR', () async {
    var acked = false;
    final h = _Harness(
      rows: ['> hello'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        crAckConfig: TuiCrAckConfig(hookSubmitAck: true),
      ),
    );
    h.surface.onPaintWait = () async {
      if (h.crCount > 0) acked = true;
    };
    final automation = TuiAutomation(
      surface: h.surface,
      writer: h.writer,
      config: h.config,
      isAcked: () => acked,
    );

    expect(
      await automation.deliverPasteAndSubmit('hello'),
      TuiDeliveryOutcome.submitted,
    );
    expect(h.crCount, 1);
  });

  test('paste baseline accepts only a fresh row below stale transcript echo', () async {
    final h = _Harness(
      rows: ['old hello', '> '],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        crAckConfig: TuiCrAckConfig(
          strategy: TuiCrAckStrategy.timed,
          pasteBaseline: true,
        ),
      ),
    );
    h.onWrite = (bytes) {
      final text = _text(bytes);
      if (text == '\x15') h.surface.show(['old hello', '> ']);
      if (text.startsWith('\x1b[200~')) h.surface.show(['old hello', '> hello']);
    };

    expect(await h.automation.deliverPasteAndSubmit('hello'), TuiDeliveryOutcome.submitted);
    expect(h.crCount, 1);
  });

  test('paste baseline rejects a stale echo when the fresh paste never lands', () async {
    final h = _Harness(
      rows: ['old hello', '> '],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        crAckConfig: TuiCrAckConfig(pasteBaseline: true),
      ),
    );
    h.onWrite = (bytes) {
      if (_text(bytes) == '\x15') h.surface.show(['old hello', '> ']);
    };

    expect(
      await h.automation.deliverPasteAndSubmit('hello'),
      TuiDeliveryOutcome.pasteNotFound,
    );
    expect(h.crCount, 0);
  });

  test('mention popup dismissal writes ESC and waits before CR', () async {
    final h = _Harness(
      rows: ['> @file'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        crAckConfig: TuiCrAckConfig(strategy: TuiCrAckStrategy.timed),
        dismissMentionPopup: true,
      ),
    );
    final stopwatch = Stopwatch()..start();

    expect(
      await h.automation.deliverPasteAndSubmit('@file'),
      TuiDeliveryOutcome.submitted,
    );
    stopwatch.stop();

    final texts = h.channel.written.map(_text).toList();
    expect(texts.indexOf('\x1b'), lessThan(texts.indexOf('\r')));
    expect(stopwatch.elapsedMilliseconds, greaterThanOrEqualTo(80));
  });

  test('anchored CR retries while the needle remains staged', () async {
    final h = _Harness(
      rows: ['> hello'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        crAckConfig: TuiCrAckConfig(strategy: TuiCrAckStrategy.composerMovesDown),
      ),
    );
    h.surface.onPaintWait = () async {
      if (h.crCount >= 3) h.surface.show(['> '], cursorRow: 0);
    };

    expect(await h.automation.deliverPasteAndSubmit('hello'), TuiDeliveryOutcome.submitted);
    expect(h.crCount, 3);
    expect(h.pasteCount, 1);
  });

  test('composerMovesDown waits pasteSettle after the needle before CR', () async {
    final h = _Harness(
      rows: ['> hello'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        crAckConfig: TuiCrAckConfig(strategy: TuiCrAckStrategy.composerMovesDown),
        pasteSettle: Duration(milliseconds: 20),
      ),
    );
    h.surface.onPaintWait = () async {
      if (h.crCount > 0) h.surface.show(['> '], cursorRow: 0);
    };
    final stopwatch = Stopwatch()..start();

    expect(await h.automation.deliverPasteAndSubmit('hello'), TuiDeliveryOutcome.submitted);
    stopwatch.stop();

    expect(stopwatch.elapsedMilliseconds, greaterThanOrEqualTo(20));
  });

  test('the active machine CR budget bounds anchored retries', () async {
    final h = _Harness(
      rows: ['> hello'],
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        crAckConfig: TuiCrAckConfig(strategy: TuiCrAckStrategy.composerMovesDown),
      ),
    );
    final machine = TuiSubmission(
      budget: const TuiSubmissionBudget(
        stagingMaxAttempts: 2,
        sendMaxCrAttempts: 0,
        sendAckTimeout: Duration(milliseconds: 500),
      ),
    )..begin();
    machine.noteNeedleFound(
      const TuiPromptAnchor(row: 0, startCol: 2, needle: 'hello'),
    );

    expect(
      await h.automation.continueSubmission(machine, 'hello'),
      TuiDeliveryOutcome.crStuck,
    );
    expect(h.crCount, 1);
  });

  test('awaitingAck resumes with the retained anchor after the needle leaves', () async {
    final h = _Harness(
      rows: ['> '],
      cursorRow: 0,
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        crAckConfig: TuiCrAckConfig(strategy: TuiCrAckStrategy.composerMovesDown),
      ),
    );
    final machine = TuiSubmission(
      budget: h.automation.submissionBudget,
    )..begin();
    machine.noteNeedleFound(
      const TuiPromptAnchor(row: 0, startCol: 2, needle: 'hello'),
    );
    machine.noteCrIssued();

    expect(
      await h.automation.continueSubmission(machine, 'hello'),
      TuiDeliveryOutcome.submitted,
    );
    expect(h.crCount, 0);
  });

  test('awaitingAck without a retained or discoverable anchor aborts safely', () async {
    final h = _Harness(rows: ['> '], cursorRow: 0);
    final machine = TuiSubmission(
      budget: h.automation.submissionBudget,
    )..begin();
    machine.noteNeedleFound();
    machine.noteCrIssued();

    expect(
      await h.automation.continueSubmission(machine, 'hello'),
      TuiDeliveryOutcome.aborted,
    );
    expect(h.crCount, 0);
  });
}

final class _Harness {
  _Harness({
    required List<String> rows,
    int cursorRow = 0,
    TuiProtocolConfig config = const TuiProtocolConfig(
      timing: TuiAutomationTiming.controlledTiming,
      crAckConfig: TuiCrAckConfig(strategy: TuiCrAckStrategy.timed),
    ),
  })
    : config = config,
      surface = ScriptedTuiSurface.fromRows(rows, cursorRow: cursorRow) {
    writer = TuiBracketedPasteWriter(
      channel,
      onWrite: (bytes) => onWrite?.call(bytes),
    );
    automation = TuiAutomation(surface: surface, writer: writer, config: config);
  }

  final InMemoryByteChannel channel = InMemoryByteChannel();
  final ScriptedTuiSurface surface;
  final TuiProtocolConfig config;
  late final TuiBracketedPasteWriter writer;
  late final TuiAutomation automation;
  void Function(Uint8List bytes)? onWrite;

  int get pasteCount => channel.written.where((bytes) => _text(bytes).startsWith('\x1b[200~')).length;
  int get clearCount => channel.written.where((bytes) => _text(bytes) == '\x15').length;
  int get crCount => channel.written.where((bytes) => _text(bytes) == '\r').length;
}

String _text(Uint8List bytes) => utf8.decode(bytes);
```

- [x] **Step 2: Run the tests to verify they fail**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_automation_test.dart
```

Expected: FAIL because `TuiDeliveryOutcome`, `TuiPasteProbe`, `TuiCrAckRunner`, and `TuiAutomation` are undefined.

- [x] **Step 3: Implement the delivery outcome**

`client/packages/teampilot-agent-tui/lib/src/tui_delivery_outcome.dart`:

```dart
enum TuiDeliveryOutcome { submitted, pasteNotFound, crStuck, aborted }
```

- [x] **Step 4: Implement paste probing and baseline capture**

`client/packages/teampilot-agent-tui/lib/src/tui_paste_probe.dart`:

```dart
import 'tui_automation_needle.dart';
import 'tui_protocol_config.dart';
import 'tui_screen_probe.dart';
import 'tui_surface.dart';

final class TuiPasteProbe {
  TuiPasteProbe({
    required TuiSurface surface,
    required TuiProtocolConfig config,
    required bool Function() isAborted,
  }) : _surface = surface,
       _config = config,
       _isAborted = isAborted;

  final TuiSurface _surface;
  final TuiProtocolConfig _config;
  final bool Function() _isAborted;

  int get probeScanRows {
    final rows = _surface.grid.rows;
    if (rows <= 0) return _config.timing.scanRows;
    return rows > _config.timing.scanRows ? rows : _config.timing.scanRows;
  }

  TuiPromptAnchor? locatePasteAck(String needle) {
    final grid = _surface.grid;
    final TuiPromptAnchor? primary;
    if (_config.crAckConfig.pasteBaseline) {
      primary = locateTuiPromptNeedle(
        grid,
        needle,
        scanRows: probeScanRows,
        bottomPad: _config.crAckConfig.pasteZoneBottomPad,
      );
    } else {
      primary = locateNeedleInCursorZone(grid, needle);
    }
    if (primary != null) return primary;
    return _config.crAckConfig.pasteBaseline
        ? locateCollapsedTuiPasteNeedle(
            grid,
            scanRows: probeScanRows,
            bottomPad: _config.crAckConfig.pasteZoneBottomPad,
          )
        : locateCollapsedPasteInCursorZone(grid);
  }

  Future<TuiPromptAnchor?> pollForNeedle(
    String needle, {
    required Duration minSettle,
    Duration? pollTimeout,
  }) async {
    if (minSettle > Duration.zero) {
      await Future<void>.delayed(minSettle);
    }
    final timeout = pollTimeout ?? _config.timing.pollTimeout;
    if (timeout <= Duration.zero) {
      await _surface.sync();
      return locatePasteAck(needle);
    }
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (_isAborted()) return null;
      await _surface.sync();
      final anchor = locatePasteAck(needle);
      if (anchor != null) return anchor;
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) break;
      final slice = _slice(remaining);
      await _waitForPaint(slice);
    }
    return null;
  }

  Future<TuiPromptAnchor?> captureBaseline(String needle) async {
    if (!_config.crAckConfig.pasteBaseline) return null;
    await _surface.sync();
    var hit = locatePasteAck(needle);
    final composerRow = tuiPasteZoneComposerRow(
      _surface.grid,
      bottomPad: _config.crAckConfig.pasteZoneBottomPad,
    );
    final timeout = _pasteBaselineClearBudget();
    if (hit == null ||
        composerRow < 0 ||
        hit.row != composerRow ||
        timeout <= Duration.zero) {
      return hit;
    }
    final deadline = DateTime.now().add(timeout);
    while (true) {
      if (hit == null || hit.row < composerRow) return hit;
      if (_isAborted() || !DateTime.now().isBefore(deadline)) return hit;
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) return hit;
      await _waitForPaint(_slice(remaining));
      await _surface.sync();
      hit = locatePasteAck(needle);
    }
  }

  Duration extraSettleForLength(String text) {
    final over = text.length - 2000;
    if (over <= 0) return Duration.zero;
    return Duration(milliseconds: (over * 0.05).round().clamp(0, 2000));
  }

  Duration pastePollBudget(String text) {
    final over = text.length - 2000;
    if (over <= 0) return _config.timing.pollTimeout;
    final extraMs = (over * 0.5).round().clamp(0, 15000);
    return _config.timing.pollTimeout + Duration(milliseconds: extraMs);
  }

  Duration _pasteBaselineClearBudget() {
    final timeout = _config.timing.pollTimeout;
    if (timeout <= Duration.zero) return Duration.zero;
    const cap = Duration(seconds: 1);
    return timeout < cap ? timeout : cap;
  }

  Duration _slice(Duration remaining) {
    final interval = _config.timing.pollInterval;
    return interval <= Duration.zero || remaining < interval
        ? remaining
        : interval;
  }

  Future<void> _waitForPaint(Duration timeout) async {
    await Future.any<void>([
      _surface.painted(timeout: timeout),
      if (_config.timing.pollInterval > Duration.zero)
        Future<void>.delayed(timeout),
    ]);
  }
}
```

- [x] **Step 5: Implement the three CR ACK strategies**

`client/packages/teampilot-agent-tui/lib/src/tui_cr_ack.dart`:

```dart
import 'tui_bracketed_paste_writer.dart';
import 'tui_delivery_outcome.dart';
import 'tui_protocol_config.dart';
import 'tui_screen_probe.dart';
import 'tui_surface.dart';

final class TuiCrAckRunner {
  TuiCrAckRunner({
    required TuiSurface surface,
    required TuiBracketedPasteWriter writer,
    required TuiProtocolConfig config,
    required TuiSubmission machine,
    required bool Function() isAcked,
    required bool Function() isAborted,
  }) : _surface = surface,
       _writer = writer,
       _config = config,
       _machine = machine,
       _isAcked = isAcked,
       _isAborted = isAborted;

  final TuiSurface _surface;
  final TuiBracketedPasteWriter _writer;
  final TuiProtocolConfig _config;
  final TuiSubmission _machine;
  final bool Function() _isAcked;
  final bool Function() _isAborted;

  Future<TuiDeliveryOutcome> run(TuiPromptAnchor anchor) {
    if (_config.crAckConfig.hookSubmitAck) {
      return _hookOnlyCr();
    }
    if (_config.crAckConfig.strategy == TuiCrAckStrategy.timed) {
      return _timedCr();
    }
    return _anchoredCr(anchor);
  }

  Future<TuiDeliveryOutcome> _hookOnlyCr() async {
    final deadline = DateTime.now().add(_config.timing.sendAckTimeout);
    final configured = _config.timing.crMaxAttempts;
    final maxTotalAttempts = configured < 1 ? 1 : configured;
    for (var attempt = 0; attempt < maxTotalAttempts; attempt++) {
      if (_isAcked()) return TuiDeliveryOutcome.submitted;
      if (_isAborted()) return TuiDeliveryOutcome.aborted;
      if (_machine.awaitingAckExpired) return TuiDeliveryOutcome.crStuck;
      await _writer.submitCr(canExecute: () => !_isAcked() && !_isAborted());
      if (_isAcked()) return TuiDeliveryOutcome.submitted;
      if (_isAborted()) return TuiDeliveryOutcome.aborted;
      final acked = await _pollForHookAck(
        deadline,
        attemptedAt: DateTime.now(),
      );
      if (acked) return TuiDeliveryOutcome.submitted;
      if (DateTime.now().isAfter(deadline) || _machine.awaitingAckExpired) {
        break;
      }
      if (attempt + 1 >= maxTotalAttempts || !_machine.canRetryCr) break;
      _machine.noteCrRetry();
    }
    return TuiDeliveryOutcome.crStuck;
  }

  Future<bool> _pollForHookAck(
    DateTime deadline, {
    required DateTime attemptedAt,
  }) async {
    final remainingTotal = deadline.difference(attemptedAt);
    if (remainingTotal <= Duration.zero) return _isAcked();
    final timeout =
        _config.timing.pollTimeout > Duration.zero &&
            _config.timing.pollTimeout < remainingTotal
        ? _config.timing.pollTimeout
        : remainingTotal;
    final pollDeadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(pollDeadline)) {
      if (_isAcked()) return true;
      if (_isAborted()) return false;
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) break;
      await _waitForPaint(_slice(remaining));
    }
    return _isAcked();
  }

  Future<TuiDeliveryOutcome> _timedCr() async {
    if (_isAcked()) return TuiDeliveryOutcome.submitted;
    if (_isAborted()) return TuiDeliveryOutcome.aborted;
    await _writer.submitCr(canExecute: () => !_isAcked() && !_isAborted());
    await Future<void>.delayed(_config.timing.afterCr);
    return TuiDeliveryOutcome.submitted;
  }

  Future<TuiDeliveryOutcome> _anchoredCr(TuiPromptAnchor anchor) async {
    final maxRetries = _config.timing.crMaxAttempts < 0
        ? 0
        : _config.timing.crMaxAttempts;
    var retries = 0;
    while (true) {
      if (_isAcked()) return TuiDeliveryOutcome.submitted;
      if (_isAborted()) return TuiDeliveryOutcome.aborted;
      if (_machine.awaitingAckExpired) return TuiDeliveryOutcome.crStuck;
      if (retries > 0) {
        if (!_machine.canRetryCr || !_crRetrySafeToResend(anchor)) {
          await _surface.sync();
          if (_isAcked()) return TuiDeliveryOutcome.submitted;
          if (_isSubmittedAfterCr(anchor)) return TuiDeliveryOutcome.submitted;
          break;
        }
      }
      await _writer.submitCr(canExecute: () => !_isAcked() && !_isAborted());
      if (_isAcked()) return TuiDeliveryOutcome.submitted;
      if (_isAborted()) return TuiDeliveryOutcome.aborted;
      await Future<void>.delayed(_config.timing.afterCr);
      if (_isAcked()) return TuiDeliveryOutcome.submitted;
      if (await _pollForCrAck(anchor)) return TuiDeliveryOutcome.submitted;
      if (retries >= maxRetries || !_machine.canRetryCr) break;
      _machine.noteCrRetry();
      retries++;
    }
    return TuiDeliveryOutcome.crStuck;
  }

  bool _crRetrySafeToResend(TuiPromptAnchor anchor) {
    switch (_config.crAckConfig.strategy) {
      case TuiCrAckStrategy.composerMovesDown:
      case TuiCrAckStrategy.anchorCellClears:
        return needleStaysInCursorZone(_surface.grid, anchor.needle);
      case TuiCrAckStrategy.timed:
        return false;
    }
  }

  Future<bool> _pollForCrAck(TuiPromptAnchor anchor) async {
    final timeout = _config.timing.pollTimeout;
    if (timeout <= Duration.zero) {
      await _surface.sync();
      return _isSubmittedAfterCr(anchor);
    }
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (_isAcked()) return true;
      if (_isAborted()) return false;
      await _surface.sync();
      if (_isSubmittedAfterCr(anchor)) return true;
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) break;
      await _waitForPaint(_slice(remaining));
    }
    await _surface.sync();
    return _isSubmittedAfterCr(anchor);
  }

  bool _isSubmittedAfterCr(TuiPromptAnchor anchor) => isTuiPromptSubmitted(
    _surface.grid,
    anchor,
    strategy: _config.crAckConfig.strategy,
    scanRows: _probeScanRows,
  );

  int get _probeScanRows {
    final rows = _surface.grid.rows;
    if (rows <= 0) return _config.timing.scanRows;
    return rows > _config.timing.scanRows ? rows : _config.timing.scanRows;
  }

  Duration _slice(Duration remaining) {
    final interval = _config.timing.pollInterval;
    return interval <= Duration.zero || remaining < interval
        ? remaining
        : interval;
  }

  Future<void> _waitForPaint(Duration timeout) async {
    await Future.any<void>([
      _surface.painted(timeout: timeout),
      if (_config.timing.pollInterval > Duration.zero)
        Future<void>.delayed(timeout),
    ]);
  }
}
```

- [x] **Step 6: Implement the focused automation orchestrator**

`client/packages/teampilot-agent-tui/lib/src/tui_automation.dart`:

```dart
import 'tui_automation_needle.dart';
import 'tui_bracketed_paste_writer.dart';
import 'tui_cr_ack.dart';
import 'tui_delivery_outcome.dart';
import 'tui_paste_probe.dart';
import 'tui_protocol_config.dart';
import 'tui_submission_machine.dart';
import 'tui_surface.dart';

final class TuiAutomation {
  TuiAutomation({
    required TuiSurface surface,
    required TuiBracketedPasteWriter writer,
    required TuiProtocolConfig config,
    bool Function()? isAcked,
    bool Function()? isAborted,
  }) : _surface = surface,
       _writer = writer,
       _config = config,
       _isAcked = isAcked ?? (() => false),
       _isAborted = isAborted ?? (() => false) {
    _pasteProbe = TuiPasteProbe(
      surface: surface,
      config: config,
      isAborted: _isAborted,
    );
  }

  final TuiSurface _surface;
  final TuiBracketedPasteWriter _writer;
  final TuiProtocolConfig _config;
  final bool Function() _isAcked;
  final bool Function() _isAborted;
  late final TuiPasteProbe _pasteProbe;

  TuiSubmissionBudget get submissionBudget => TuiSubmissionBudget(
    stagingMaxAttempts: _config.timing.stagingMaxAttempts,
    stagingRetryInterval: _config.timing.stagingRetryInterval,
    sendMaxCrAttempts: _config.timing.crMaxAttempts,
    sendAckTimeout: _config.timing.sendAckTimeout,
  );

  bool isTextVisible(String text) =>
      _pasteProbe.locatePasteAck(TuiAutomationNeedle.forText(text)) != null;

  Future<TuiDeliveryOutcome> deliverPasteAndSubmit(String text) {
    final machine = TuiSubmission(budget: submissionBudget)..begin();
    return continueSubmission(machine, text);
  }

  Future<TuiDeliveryOutcome> continueSubmission(
    TuiSubmission machine,
    String text,
  ) async {
    if (_isAcked()) {
      machine.noteAckedWhileStaging();
      return _machineOutcome(machine);
    }
    if (_isAborted()) {
      machine.abort();
      return _machineOutcome(machine);
    }
    return _driveToTerminal(machine, text);
  }

  Future<TuiDeliveryOutcome> _driveToTerminal(
    TuiSubmission machine,
    String text,
  ) async {
    var anchor = machine.stagedAnchor ?? _stagedAnchor(text);
    while (!machine.isTerminal) {
      switch (machine.phase) {
        case TuiSubmissionPhase.staging:
          anchor = await _stagingOnce(machine, text);
          if (machine.phase == TuiSubmissionPhase.staging) {
            if (_isAcked()) {
              machine.noteAckedWhileStaging();
              return _machineOutcome(machine);
            }
            if (_isAborted()) {
              machine.abort();
              return _machineOutcome(machine);
            }
            if (machine.canRetryStaging) {
              if (_config.timing.stagingRetryInterval > Duration.zero) {
                await Future<void>.delayed(_config.timing.stagingRetryInterval);
              }
              continue;
            }
            machine.noteStagingMiss();
            return _machineOutcome(machine);
          }
          continue;
        case TuiSubmissionPhase.pasted:
        case TuiSubmissionPhase.awaitingAck:
          if (anchor == null) {
            machine.abort();
            continue;
          }
          await _sendOnce(machine, anchor, text);
          continue;
        case TuiSubmissionPhase.idle:
        case TuiSubmissionPhase.done:
        case TuiSubmissionPhase.failed:
        case TuiSubmissionPhase.aborted:
          return _machineOutcome(machine);
      }
    }
    return _machineOutcome(machine);
  }

  Future<TuiPromptAnchor?> _stagingOnce(
    TuiSubmission machine,
    String text,
  ) async {
    machine.noteStagingAttempt();
    bool canExecute() => !_isAcked() && !_isAborted();
    await _surface.sync();
    await _writer.clearStagedInput(canExecute: canExecute);
    await Future<void>.delayed(_config.timing.afterClear);
    final needle = TuiAutomationNeedle.forText(text);
    final preBaseline = await _pasteProbe.captureBaseline(needle);
    await _writer.pasteText(text, canExecute: canExecute);
    final anchor = await _pasteProbe.pollForNeedle(
      needle,
      minSettle:
          _config.pasteSettle +
          _config.timing.afterPaste +
          _pasteProbe.extraSettleForLength(text),
      pollTimeout: _pasteProbe.pastePollBudget(text),
    );
    if (anchor == null) return null;
    if (preBaseline != null && anchor.row <= preBaseline.row) return null;
    machine.noteNeedleFound(anchor);
    return anchor;
  }

  Future<void> _sendOnce(
    TuiSubmission machine,
    TuiPromptAnchor anchor,
    String text,
  ) async {
    if (machine.phase == TuiSubmissionPhase.pasted) {
      await _settleAfterPasteAck();
      if (_config.dismissMentionPopup && text.contains('@')) {
        await _writer.dismissComposerPopup(
          canExecute: () => !_isAcked() && !_isAborted(),
        );
        final delay = _config.timing.afterDismissPopup > Duration.zero
            ? _config.timing.afterDismissPopup
            : const Duration(milliseconds: 150);
        await Future<void>.delayed(delay);
      }
      machine.noteCrIssued();
    }
    if (machine.phase != TuiSubmissionPhase.awaitingAck) return;
    if (_isAcked()) {
      machine.noteSubmitted();
      return;
    }
    if (_isAborted()) {
      machine.abort();
      return;
    }
    if (!_config.crAckConfig.hookSubmitAck &&
        _config.crAckConfig.strategy != TuiCrAckStrategy.timed &&
        isTuiPromptSubmitted(
          _surface.grid,
          anchor,
          strategy: _config.crAckConfig.strategy,
          scanRows: _pasteProbe.probeScanRows,
        )) {
      machine.noteSubmitted();
      return;
    }
    final outcome = await TuiCrAckRunner(
      surface: _surface,
      writer: _writer,
      config: _config,
      machine: machine,
      isAcked: _isAcked,
      isAborted: _isAborted,
    ).run(anchor);
    switch (outcome) {
      case TuiDeliveryOutcome.submitted:
        machine.noteSubmitted();
      case TuiDeliveryOutcome.crStuck:
        machine.noteSendExhausted();
      case TuiDeliveryOutcome.aborted:
        machine.abort();
      case TuiDeliveryOutcome.pasteNotFound:
        machine.abort();
    }
  }

  TuiPromptAnchor? _stagedAnchor(String text) => _pasteProbe.locatePasteAck(
    TuiAutomationNeedle.forText(text),
  );

  Future<void> _settleAfterPasteAck() async {
    if (_config.crAckConfig.strategy != TuiCrAckStrategy.composerMovesDown) {
      return;
    }
    final extra = _config.timing.afterPasteAck > _config.pasteSettle
        ? _config.timing.afterPasteAck
        : _config.pasteSettle;
    if (extra > Duration.zero) await Future<void>.delayed(extra);
  }

  TuiDeliveryOutcome _machineOutcome(TuiSubmission machine) =>
      switch (machine.phase) {
        TuiSubmissionPhase.done => TuiDeliveryOutcome.submitted,
        TuiSubmissionPhase.failed =>
          machine.failedReason == TuiSubmissionOutcome.crStuck
              ? TuiDeliveryOutcome.crStuck
              : TuiDeliveryOutcome.pasteNotFound,
        TuiSubmissionPhase.aborted => TuiDeliveryOutcome.aborted,
        _ => throw StateError(
          'submission machine ended non-terminal: ${machine.phase}',
        ),
      };
}
```

- [x] **Step 7: Export the automation APIs**

Replace `client/packages/teampilot-agent-tui/lib/teampilot_agent_tui.dart` with:

```dart
export 'src/tui_ack_timing.dart';
export 'src/tui_activity_tracker.dart';
export 'src/tui_automation.dart';
export 'src/tui_automation_needle.dart';
export 'src/tui_bracketed_paste_writer.dart';
export 'src/tui_cr_ack.dart';
export 'src/tui_delivery_outcome.dart';
export 'src/tui_input_command_queue.dart';
export 'src/tui_input_readiness.dart';
export 'src/tui_paste_probe.dart';
export 'src/tui_protocol_config.dart';
export 'src/tui_protocol_event.dart';
export 'src/tui_reinject_guard.dart';
export 'src/tui_screen_probe.dart';
export 'src/tui_submission_machine.dart';
export 'src/tui_surface.dart';
```

- [x] **Step 8: Format, analyze, and test**

```bash
cd client/packages/teampilot-agent-tui && dart format lib test
cd client/packages/teampilot-agent-tui && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_automation_test.dart
```

Expected: `No issues found!` and `All tests passed!` with 12 tests.

- [x] **Step 9: Run the file-size purity gate**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_purity_test.dart
```

Expected: `All tests passed!` with 4 tests; no `lib/src` file exceeds 600 lines.

- [x] **Step 10: Commit**

```bash
git add client/packages/teampilot-agent-tui
git commit -m "feat(agent-tui): port paste probing CR ACK and automation"
```

Expected: one commit; the legacy 851-line automation file has no new package counterpart over 600 lines.

---

### Task 7: Implement `TuiSeatChannel`, readiness gating, and the real protocol-driver seam

**Files:**
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_seat_channel.dart`
- Create: `client/packages/teampilot-agent-tui/lib/src/tui_protocol_driver.dart`
- Create: `client/packages/teampilot-agent-tui/test/tui_protocol_driver_test.dart`
- Create: `client/packages/teampilot-agent-tui/test/tui_seat_channel_test.dart`
- Modify: `client/packages/teampilot-agent-tui/lib/src/tui_protocol_config.dart`
- Modify: `client/packages/teampilot-agent-tui/lib/teampilot_agent_tui.dart`

**Interfaces:**
- Consumes: contracts `ProtocolDriver`, `ProtocolSessionContext`, `ByteChannel`, `SeatChannel`, `SeatSignal`, `SeatSubmission`, `SeatSubmissionResult`, `SeatSubmissionStatus`, `SeatCancelRequest`, `SeatInteractionResponse`, `AgentProtocol`; all prior TUI components.
- Produces:
  - `final class TuiSeatChannel implements SeatChannel`, constructed with `ByteChannel byteChannel`, `TuiSurface surface`, `Stream<TuiProtocolEvent> protocolEvents`, and `TuiProtocolConfig config`.
  - Public read-only `bool get isReady` and `int get pendingSubmissionCount`; the count includes pre-readiness waiters and queued submissions.
  - Readiness boot gates send fenced CR nudges rate-limited by `TuiProtocolConfig.bootGateNudgeGap` (default 600 ms) until the gate clears.
  - Active-turn finalization is centralized and restarts the tracked drain future so accepted turns cannot strand queued work.
  - `final class TuiProtocolDriver implements ProtocolDriver`, constructed with `TuiProtocolConfig config`, `TuiSurface Function(ByteChannel channel) surfaceFactory`, and `Stream<TuiProtocolEvent> Function(ByteChannel channel) eventsFactory`.
  - `TuiProtocolDriver.attach` accepts only `AgentProtocol.tui`; a non-null `ProtocolSessionContext.nativeSession` throws `UnsupportedError` because TUI native-session resume is not part of Plan 5A.

- [x] **Step 1: Write the driver tests**

`client/packages/teampilot-agent-tui/test/tui_protocol_driver_test.dart`:

```dart
import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

import 'support/controlled_tui_protocol_events.dart';
import 'support/scripted_tui_surface.dart';

void main() {
  test('attach rejects a non-TUI protocol context', () async {
    final channel = InMemoryByteChannel();
    final driver = _driver();

    await expectLater(
      driver.attach(
        channel,
        const ProtocolSessionContext(
          protocol: AgentProtocol.acp,
          launchPlanDigest: 'digest',
          securityPolicy: LaunchSecurityPolicy.fullAccess,
        ),
      ),
      throwsA(isA<ArgumentError>()),
    );
    await channel.close();
  });

  test('attach rejects unsupported native-session resume without fallback', () async {
    final channel = InMemoryByteChannel();
    final driver = _driver();

    await expectLater(
      driver.attach(
        channel,
        const ProtocolSessionContext(
          protocol: AgentProtocol.tui,
          launchPlanDigest: 'digest',
          securityPolicy: LaunchSecurityPolicy.fullAccess,
          nativeSession: NativeSessionHandle('native-1'),
        ),
      ),
      throwsA(isA<UnsupportedError>()),
    );
    await channel.close();
  });

  test('attach feeds bytes to the surface and buffers an early ready signal', () async {
    final channel = InMemoryByteChannel();
    final surface = ScriptedTuiSurface.fromRows(['> ready'], cursorRow: 0);
    final events = ControlledTuiProtocolEvents();
    final seat = await _driver(surface: surface, events: events.stream).attach(
      channel,
      _context,
    );

    channel.emitStdout(utf8.encode('ready\n'));
    await Future<void>.delayed(Duration.zero);

    expect(surface.fed.single, utf8.encode('ready\n'));
    expect(surface.syncCalls, greaterThan(0));
    expect(await seat.signals.first, isA<SeatReadySignal>());

    await seat.close();
    await events.close();
  });

  test('readiness dwell restarts when the probe window changes', () async {
    final channel = InMemoryByteChannel();
    final surface = ScriptedTuiSurface.fromRows(['> one'], cursorRow: 0);
    final events = ControlledTuiProtocolEvents();
    final config = TuiProtocolConfig(
      timing: TuiAutomationTiming.controlledTiming,
      bootQuietAfter: Duration.zero,
      readinessPollInterval: const Duration(milliseconds: 1),
      readiness: const TuiInputReadiness(
        readyNeedles: ['> '],
        readyDwell: Duration(milliseconds: 30),
      ),
    );
    final seat = await _driver(
      config: config,
      surface: surface,
      events: events.stream,
    ).attach(channel, _context);
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);

    channel.emitStdout(utf8.encode('ready\n'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    surface.show(['> two'], cursorRow: 0);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(signals.whereType<SeatReadySignal>(), isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(signals.whereType<SeatReadySignal>(), hasLength(1));

    await sub.cancel();
    await seat.close();
    await events.close();
  });
}

const _context = ProtocolSessionContext(
  protocol: AgentProtocol.tui,
  launchPlanDigest: 'digest',
  securityPolicy: LaunchSecurityPolicy.fullAccess,
);

TuiProtocolDriver _driver({
  TuiProtocolConfig config = const TuiProtocolConfig(
    timing: TuiAutomationTiming.controlledTiming,
    bootQuietAfter: Duration.zero,
    readinessPollInterval: Duration(milliseconds: 1),
  ),
  ScriptedTuiSurface? surface,
  Stream<TuiProtocolEvent>? events,
}) => TuiProtocolDriver(
  config: config,
  surfaceFactory: (_) => surface ?? ScriptedTuiSurface.fromRows(['> ready']),
  eventsFactory: (_) => events ?? const Stream<TuiProtocolEvent>.empty(),
);
```

- [x] **Step 2: Write the seat-channel tests**

`client/packages/teampilot-agent-tui/test/tui_seat_channel_test.dart`:

```dart
import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

import 'support/controlled_tui_protocol_events.dart';
import 'support/scripted_tui_surface.dart';

void main() {
  test('submit waits for readiness and writes only after the surface is ready', () async {
    final h = _Harness();
    final submitted = h.seat.submit(
      const SeatSubmission(deliveryId: 'd1', text: 'hello'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(h.channel.written, isEmpty);

    await h.becomeReady();
    expect((await submitted).status, SeatSubmissionStatus.submitted);
    await _waitFor(() => h.pasteCount == 1);
  });

  test('hook ACK and idle map to acknowledged running and completed signals', () async {
    final h = _Harness();
    final signals = <SeatSignal>[];
    final sub = h.seat.signals.listen(signals.add);
    await h.becomeReady();

    expect(
      (await h.seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'hello'))).status,
      SeatSubmissionStatus.submitted,
    );
    h.events.emit(const TuiHookAcknowledged(deliveryId: 'd1'));
    h.events.emit(const TuiIdleObserved(deliveryId: 'd1'));
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(signals.whereType<PromptAcknowledgedSignal>().single.deliveryId, 'd1');
    expect(signals.whereType<TurnStartedSignal>().single.deliveryId, 'd1');
    expect(signals.whereType<TurnCompletedSignal>().single.deliveryId, 'd1');
    expect(
      signals.indexWhere((s) => s is PromptAcknowledgedSignal),
      lessThan(signals.indexWhere((s) => s is TurnStartedSignal)),
    );
    expect(
      signals.indexWhere((s) => s is TurnStartedSignal),
      lessThan(signals.indexWhere((s) => s is TurnCompletedSignal)),
    );

    await sub.cancel();
    await h.seat.close();
    await h.events.close();
  });

  test('byte-channel exit maps to SeatClosedSignal', () async {
    final h = _Harness();
    final closed = h.seat.signals.firstWhere((signal) => signal is SeatClosedSignal);

    h.channel.finish(7);

    expect(await closed, isA<SeatClosedSignal>());
    await h.seat.close();
    await h.events.close();
  });

  test('close is idempotent and prevents later submits', () async {
    final h = _Harness();
    await h.becomeReady();

    await h.seat.close();
    await h.seat.close();
    final result = await h.seat.submit(
      const SeatSubmission(deliveryId: 'late', text: 'ignored'),
    );

    expect(result.status, SeatSubmissionStatus.failed);
    expect(h.pasteCount, 0);
    await h.events.close();
  });
}

final class _Harness {
  _Harness()
    : channel = InMemoryByteChannel(),
      surface = ScriptedTuiSurface.fromRows(['> ready'], cursorRow: 0),
      events = ControlledTuiProtocolEvents() {
    seat = TuiSeatChannel(
      byteChannel: channel,
      surface: surface,
      protocolEvents: events.stream,
      config: const TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        bootQuietAfter: Duration.zero,
        readinessPollInterval: Duration(milliseconds: 1),
        crAckConfig: TuiCrAckConfig(hookSubmitAck: true),
      ),
    );
  }

  final InMemoryByteChannel channel;
  final ScriptedTuiSurface surface;
  final ControlledTuiProtocolEvents events;
  late final TuiSeatChannel seat;

  int get pasteCount => channel.written
      .where((bytes) => utf8.decode(bytes).startsWith('\x1b[200~'))
      .length;

  Future<void> becomeReady() async {
    final ready = seat.signals.firstWhere((signal) => signal is SeatReadySignal);
    channel.emitStdout(utf8.encode('ready\n'));
    surface.show(['> ready'], cursorRow: 0);
    await ready;
  }
}

Future<void> _waitFor(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 1));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(predicate(), isTrue);
}
```

- [x] **Step 3: Run the tests to verify they fail**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_protocol_driver_test.dart test/tui_seat_channel_test.dart
```

Expected: FAIL because `TuiProtocolDriver` and `TuiSeatChannel` are undefined.

- [x] **Step 4: Implement `TuiSeatChannel`**

First extend `client/packages/teampilot-agent-tui/lib/src/tui_protocol_config.dart`: add `this.bootGateNudgeGap = const Duration(milliseconds: 600),` after `readinessPollInterval`, add `final Duration bootGateNudgeGap;` after that field, and add `bootGateNudgeGap,` to `props`. The constructor rejects a non-positive gap at `TuiSeatChannel` construction.

`client/packages/teampilot-agent-tui/lib/src/tui_seat_channel.dart`:

```dart
import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'tui_activity_tracker.dart';
import 'tui_automation.dart';
import 'tui_bracketed_paste_writer.dart';
import 'tui_delivery_outcome.dart';
import 'tui_input_readiness.dart';
import 'tui_protocol_config.dart';
import 'tui_protocol_event.dart';
import 'tui_screen_probe.dart';
import 'tui_submission_machine.dart';
import 'tui_surface.dart';

final class TuiSeatChannel implements SeatChannel {
  TuiSeatChannel({
    required ByteChannel byteChannel,
    required TuiSurface surface,
    required Stream<TuiProtocolEvent> protocolEvents,
    required TuiProtocolConfig config,
  }) : _byteChannel = byteChannel,
       _surface = surface,
       _config = config {
    if (config.readinessPollInterval <= Duration.zero) {
      throw ArgumentError.value(
        config.readinessPollInterval,
        'config.readinessPollInterval',
        'must be greater than zero',
      );
    }
    if (config.bootGateNudgeGap <= Duration.zero) {
      throw ArgumentError.value(
        config.bootGateNudgeGap,
        'config.bootGateNudgeGap',
        'must be greater than zero',
      );
    }
    _controller = StreamController<SeatSignal>.broadcast(
      onListen: _onListen,
      onCancel: _onCancel,
    );
    _writer = TuiBracketedPasteWriter(byteChannel);
    _surfaceWatch = TuiInputSurfaceWatch();
    _activity = TuiActivityTracker(
      idleAfter: config.idleAfter,
      bootQuietAfter: config.bootQuietAfter,
      bootMaxWait: config.bootMaxWait,
      onBootFrameChanged: (_) {
        unawaited(_evaluateReadiness());
      },
    );
    _inputSubscription = byteChannel.input.listen(
      (bytes) {
        unawaited(_onBytes(bytes));
      },
      onError: (Object error, StackTrace stackTrace) =>
          _transportFailed(error, stackTrace),
    );
    _eventSubscription = protocolEvents.listen(
      _onProtocolEvent,
      onError: (Object error, StackTrace stackTrace) =>
          _transportFailed(error, stackTrace),
    );
    unawaited(
      byteChannel.exitCode.then(
        (_) => _onExit(),
        onError: (Object error, StackTrace stackTrace) =>
            _transportFailed(error, stackTrace),
      ),
    );
    _readinessTimer = Timer.periodic(config.readinessPollInterval, (_) {
      unawaited(_evaluateReadiness());
    });
  }

  final ByteChannel _byteChannel;
  final TuiSurface _surface;
  final TuiProtocolConfig _config;
  late final StreamController<SeatSignal> _controller;
  late final TuiBracketedPasteWriter _writer;
  late final TuiInputSurfaceWatch _surfaceWatch;
  late final TuiActivityTracker _activity;
  late final StreamSubscription<Uint8List> _inputSubscription;
  late final StreamSubscription<TuiProtocolEvent> _eventSubscription;
  Timer? _readinessTimer;

  final _ready = Completer<void>();
  final _pending = Queue<SeatSubmission>();
  final _readinessWaiters =
      <String, ({SeatSubmission submission, Completer<SeatSubmissionResult> result})>{};
  final _pendingSignals = <SeatSignal>[];
  bool _isReady = false;
  bool _closed = false;
  bool _aborted = false;
  bool _exitReported = false;
  bool _hasListener = false;
  int _listenerCount = 0;
  bool _draining = false;
  Future<void>? _drainFuture;
  String _lastProbeWindow = '';
  DateTime? _lastBootGateNudgeAt;
  SeatSubmission? _active;
  bool _accepted = false;
  bool _cancelRequested = false;

  @override
  Stream<SeatSignal> get signals => _controller.stream;

  bool get isReady => _isReady;
  int get pendingSubmissionCount => _pending.length;

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async {
    if (_closed || _aborted) {
      return const SeatSubmissionResult(
        status: SeatSubmissionStatus.failed,
        message: 'TUI seat is closed',
      );
    }
    if (!_isReady) {
      final existing = _readinessWaiters[submission.deliveryId];
      if (existing != null) {
        if (existing.submission.text != submission.text) {
          throw StateError(
            'delivery ${submission.deliveryId} already has different text',
          );
        }
        return existing.result.future;
      }
      final waiter = (
        submission: submission,
        result: Completer<SeatSubmissionResult>(),
      );
      _readinessWaiters[submission.deliveryId] = waiter;
      return waiter.result.future;
    }
    _pending.add(submission);
    _scheduleDrain();
    return const SeatSubmissionResult(status: SeatSubmissionStatus.submitted);
  }

  @override
  Future<void> cancel(SeatCancelRequest request) async {
    final waiter = _readinessWaiters.remove(request.deliveryId);
    if (waiter != null) {
      if (!waiter.result.isCompleted) {
        waiter.result.complete(
          SeatSubmissionResult(
            status: SeatSubmissionStatus.failed,
            message: 'TUI submission was cancelled before readiness',
          ),
        );
      }
      return;
    }
    var removedQueued = false;
    _pending.removeWhere((submission) {
      if (submission.deliveryId != request.deliveryId) return false;
      removedQueued = true;
      return true;
    });
    if (removedQueued) {
      _emit(TurnCancelledSignal(deliveryId: request.deliveryId));
      _scheduleDrain();
      return;
    }
    if (!_matches(request.deliveryId)) return;
    _cancelRequested = true;
    await _writer.writeInterrupt(
      _config.interruptPlan,
      canExecute: () => !_closed && !_aborted,
    );
    if (_matches(request.deliveryId)) _finishActive(TurnCancelledSignal(
      deliveryId: request.deliveryId,
    ));
  }

  @override
  Future<void> respond(SeatInteractionResponse response) {
    throw UnsupportedError(
      'TUI interaction decoding is not part of the Plan 5A driver: '
      '${response.interactionId}',
    );
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _aborted = true;
    _readinessTimer?.cancel();
    _readinessTimer = null;
    _activity.disposePresencePush();
    _pending.clear();
    _active = null;
    _failReadinessWaiters('TUI seat closed before readiness');
    if (!_ready.isCompleted) _ready.complete();
    await _inputSubscription.cancel();
    await _eventSubscription.cancel();
    await _byteChannel.close();
    final drain = _drainFuture;
    if (drain != null) await drain;
    await _controller.close();
  }

  void _scheduleDrain() {
    if (_closed || _aborted || _draining || _drainFuture != null) return;
    if (_active != null || _pending.isEmpty) return;
    final future = _drain();
    _drainFuture = future.whenComplete(() {
      _drainFuture = null;
    });
    unawaited(_drainFuture!);
  }

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    try {
      while (!_closed && !_aborted && _active == null && _pending.isNotEmpty) {
        final submission = _pending.removeFirst();
        _active = submission;
        _accepted = false;
        _cancelRequested = false;
        _activity.latchTurnQuietBaseline();
        final machine = TuiSubmission(budget: _submissionBudget)..begin();
        final automation = TuiAutomation(
          surface: _surface,
          writer: _writer,
          config: _config,
          isAcked: () => _accepted,
          isAborted: () =>
              _aborted ||
              _cancelRequested ||
              !_matches(submission.deliveryId),
        );
        try {
          final outcome = await automation.deliverPasteAndSubmit(
            submission.text,
          );
          if (!_matches(submission.deliveryId)) continue;
          if (_cancelRequested) {
            _finishActive(TurnCancelledSignal(deliveryId: submission.deliveryId));
            continue;
          }
          if (_accepted) continue;
          switch (outcome) {
            case TuiDeliveryOutcome.submitted:
              _acceptActive();
            case TuiDeliveryOutcome.pasteNotFound:
            case TuiDeliveryOutcome.crStuck:
              _finishActive(TurnFailedSignal(
                deliveryId: submission.deliveryId,
                message: 'TUI submission was not confirmed: $outcome',
              ));
            case TuiDeliveryOutcome.aborted:
              _finishActive(TurnFailedSignal(
                deliveryId: submission.deliveryId,
                message: 'TUI submission was aborted',
              ));
          }
        } on Object catch (error, stackTrace) {
          _transportFailed(error, stackTrace);
          return;
        }
      }
    } finally {
      _draining = false;
      if (!_closed && !_aborted && _active == null && _pending.isNotEmpty) {
        _scheduleDrain();
      }
    }
  }

  TuiSubmissionBudget get _submissionBudget => TuiSubmissionBudget(
    stagingMaxAttempts: _config.timing.stagingMaxAttempts,
    stagingRetryInterval: _config.timing.stagingRetryInterval,
    sendMaxCrAttempts: _config.timing.crMaxAttempts,
    sendAckTimeout: _config.timing.sendAckTimeout,
  );

  Future<void> _onBytes(Uint8List bytes) async {
    if (_closed || _aborted) return;
    try {
      _activity.notePtyBytes(bytes);
      _surface.feed(bytes);
      await _surface.sync();
      await _evaluateReadiness();
    } on Object catch (error, stackTrace) {
      _transportFailed(error, stackTrace);
    }
  }

  Future<void> _evaluateReadiness() async {
    if (_closed || _aborted || _isReady) return;
    try {
      await _surface.sync();
      if (_closed || _aborted || _isReady) return;
      final probeWindow = describeTuiProbeWindow(
        _surface.grid,
        scanRows: _probeScanRows,
      );
      _lastProbeWindow = probeWindow;
      if (_config.readiness.needsBootGateNudge(probeWindow)) {
        _maybeNudgeBootGate();
        return;
      }
      if (!_activity.isBootFrameReady) return;
      if (!_surfaceWatch.observe(
        readiness: _config.readiness,
        probeWindow: probeWindow,
      )) {
        return;
      }
      _isReady = true;
      _readinessTimer?.cancel();
      _readinessTimer = null;
      if (!_ready.isCompleted) _ready.complete();
      _promoteReadinessWaiters();
      _emit(const SeatReadySignal());
    } on Object catch (error, stackTrace) {
      _transportFailed(error, stackTrace);
    }
  }

  int get _probeScanRows {
    final rows = _surface.grid.rows;
    if (rows <= 0) return _config.timing.scanRows;
    return rows > _config.timing.scanRows ? rows : _config.timing.scanRows;
  }

  void _maybeNudgeBootGate() {
    final now = DateTime.now();
    final last = _lastBootGateNudgeAt;
    if (last != null && now.difference(last) < _config.bootGateNudgeGap) return;
    _lastBootGateNudgeAt = now;
    unawaited(
      _writer.submitCr(
        canExecute: () =>
            !_closed &&
            !_aborted &&
            !_isReady &&
            _config.readiness.needsBootGateNudge(_lastProbeWindow),
      ),
    );
  }

  void _promoteReadinessWaiters() {
    final waiters = List.of(_readinessWaiters.values);
    _readinessWaiters.clear();
    for (final waiter in waiters) {
      _pending.add(waiter.submission);
      if (!waiter.result.isCompleted) {
        waiter.result.complete(
          const SeatSubmissionResult(status: SeatSubmissionStatus.submitted),
        );
      }
    }
    _scheduleDrain();
  }

  void _failReadinessWaiters(String message) {
    final waiters = List.of(_readinessWaiters.values);
    _readinessWaiters.clear();
    for (final waiter in waiters) {
      if (!waiter.result.isCompleted) {
        waiter.result.complete(
          SeatSubmissionResult(
            status: SeatSubmissionStatus.failed,
            message: message,
          ),
        );
      }
    }
  }

  void _onProtocolEvent(TuiProtocolEvent event) {
    if (_closed || _aborted) return;
    switch (event) {
      case TuiHookAcknowledged():
        if (_matches(event.deliveryId)) _acceptActive();
      case TuiIdleObserved():
        final active = _active;
        if (active == null ||
            (event.deliveryId != null &&
                event.deliveryId != active.deliveryId)) {
          return;
        }
        if (_accepted) {
          _finishActive(TurnCompletedSignal(deliveryId: active.deliveryId));
        } else if (_config.crAckConfig.hookSubmitAck) {
          _finishActive(TurnFailedSignal(
            deliveryId: active.deliveryId,
            message: 'TUI went idle without the authoritative submit hook',
          ));
        } else {
          _acceptActive();
          _finishActive(TurnCompletedSignal(deliveryId: active.deliveryId));
        }
      case TuiTurnCancelled():
        final cancelled = _active;
        if (cancelled == null ||
            (event.deliveryId != null &&
                event.deliveryId != cancelled.deliveryId)) {
          return;
        }
        _finishActive(TurnCancelledSignal(deliveryId: cancelled.deliveryId));
      case TuiProcessExited():
        _onExit();
    }
  }

  void _acceptActive() {
    final active = _active;
    if (active == null || _accepted) return;
    _accepted = true;
    _emit(PromptAcknowledgedSignal(deliveryId: active.deliveryId));
    _emit(TurnStartedSignal(deliveryId: active.deliveryId));
  }

  void _finishActive(SeatSignal signal) {
    final active = _active;
    if (active == null) return;
    _active = null;
    _accepted = false;
    _cancelRequested = false;
    _emit(signal);
    _scheduleDrain();
  }

  void _onExit() {
    if (_closed || _exitReported) return;
    _exitReported = true;
    _aborted = true;
    _pending.clear();
    _failReadinessWaiters('TUI process exited before readiness');
    _readinessTimer?.cancel();
    _readinessTimer = null;
    _activity.disposePresencePush();
    if (!_ready.isCompleted) _ready.complete();
    _emit(const SeatClosedSignal());
  }

  void _transportFailed(Object error, StackTrace stackTrace) {
    if (_closed || _aborted) return;
    _aborted = true;
    _pending.clear();
    _failReadinessWaiters('TUI transport failed before readiness');
    _readinessTimer?.cancel();
    _readinessTimer = null;
    _activity.disposePresencePush();
    if (!_ready.isCompleted) _ready.complete();
    _emit(ConnectionLostSignal(message: 'TUI transport failed: $error'));
    final active = _active;
    if (active != null) {
      _finishActive(TurnFailedSignal(
        deliveryId: active.deliveryId,
        message: 'TUI transport failed: $error',
      ));
    }
  }

  bool _matches(String? deliveryId) {
    final active = _active;
    return active != null &&
        (deliveryId == null || deliveryId == active.deliveryId);
  }

  void _emit(SeatSignal signal) {
    if (_controller.isClosed) return;
    if (_hasListener) {
      _controller.add(signal);
    } else {
      _pendingSignals.add(signal);
    }
  }

  void _onListen() {
    _listenerCount++;
    _hasListener = true;
    final pending = List<SeatSignal>.of(_pendingSignals);
    _pendingSignals.clear();
    for (final signal in pending) {
      if (!_controller.isClosed) _controller.add(signal);
    }
  }

  void _onCancel() {
    _listenerCount--;
    if (_listenerCount == 0) _hasListener = false;
  }
}
```

- [x] **Step 5: Implement the actual `ProtocolDriver`**

`client/packages/teampilot-agent-tui/lib/src/tui_protocol_driver.dart`:

```dart
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'tui_protocol_config.dart';
import 'tui_protocol_event.dart';
import 'tui_seat_channel.dart';
import 'tui_surface.dart';

final class TuiProtocolDriver implements ProtocolDriver {
  const TuiProtocolDriver({
    required this.config,
    required this.surfaceFactory,
    required this.eventsFactory,
  });

  final TuiProtocolConfig config;
  final TuiSurface Function(ByteChannel channel) surfaceFactory;
  final Stream<TuiProtocolEvent> Function(ByteChannel channel) eventsFactory;

  @override
  Future<SeatChannel> attach(
    ByteChannel channel,
    ProtocolSessionContext context,
  ) async {
    if (context.protocol != AgentProtocol.tui) {
      throw ArgumentError.value(
        context.protocol,
        'context.protocol',
        'expected AgentProtocol.tui',
      );
    }
    if (context.nativeSession != null) {
      throw UnsupportedError(
        'TUI native-session resume is not part of the Plan 5A driver',
      );
    }
    return TuiSeatChannel(
      byteChannel: channel,
      surface: surfaceFactory(channel),
      protocolEvents: eventsFactory(channel),
      config: config,
    );
  }
}
```

- [x] **Step 6: Export the driver**

Replace `client/packages/teampilot-agent-tui/lib/teampilot_agent_tui.dart` with:

```dart
export 'src/tui_ack_timing.dart';
export 'src/tui_activity_tracker.dart';
export 'src/tui_automation.dart';
export 'src/tui_automation_needle.dart';
export 'src/tui_bracketed_paste_writer.dart';
export 'src/tui_cr_ack.dart';
export 'src/tui_delivery_outcome.dart';
export 'src/tui_input_command_queue.dart';
export 'src/tui_input_readiness.dart';
export 'src/tui_paste_probe.dart';
export 'src/tui_protocol_config.dart';
export 'src/tui_protocol_driver.dart';
export 'src/tui_protocol_event.dart';
export 'src/tui_reinject_guard.dart';
export 'src/tui_screen_probe.dart';
export 'src/tui_seat_channel.dart';
export 'src/tui_submission_machine.dart';
export 'src/tui_surface.dart';
```

- [x] **Step 7: Format, analyze, and test**

```bash
cd client/packages/teampilot-agent-tui && dart format lib test
cd client/packages/teampilot-agent-tui && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_protocol_driver_test.dart test/tui_seat_channel_test.dart
```

Expected: `No issues found!` and `All tests passed!` with 8 tests.

- [x] **Step 8: Run the purity and file-size gates**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_purity_test.dart
```

Expected: `All tests passed!` with 4 tests; `tui_seat_channel.dart` and `tui_protocol_driver.dart` are each at or below 600 lines and contain no host imports.

- [x] **Step 9: Commit**

```bash
git add client/packages/teampilot-agent-tui
git commit -m "feat(agent-tui): implement protocol driver and seat channel seam"
```

Expected: one commit; `ProtocolDriver.attach(ByteChannel, ProtocolSessionContext)` is implemented rather than adapted through an app facade.

---

### Task 8: Cover seat fences, cancellation, exit, and end-to-end runtime composition

**Files:**
- Create: `client/packages/teampilot-agent-tui/test/tui_seat_channel_behavior_test.dart`
- Create: `client/packages/teampilot-agent-tui/test/tui_seat_composition_test.dart`

**Interfaces:**
- Consumes: Task 7 `TuiProtocolDriver`, `TuiSeatChannel`; contracts `CompositeSeatConnector`, `ByteTransport`, `SeatLaunchSpecResolver`, `SeatRuntime`, `SeatSnapshot`, `PromptRequest`, `PromptReceipt`; test support from Task 1.
- Produces: no new public API. Tests prove stale-hook rejection, hook authority, local/native cancellation, CR fence closure, process-exit mapping, explicit unsupported interaction responses, and `CompositeSeatConnector + TuiProtocolDriver + SeatRuntime` completion.

- [x] **Step 1: Write the seat behavior tests**

`client/packages/teampilot-agent-tui/test/tui_seat_channel_behavior_test.dart`:

```dart
import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

import 'support/controlled_tui_protocol_events.dart';
import 'support/scripted_tui_surface.dart';

void main() {
  test('a hook for another delivery cannot acknowledge the active delivery', () async {
    final h = _Harness();
    final signals = <SeatSignal>[];
    final sub = h.seat.signals.listen(signals.add);
    await h.becomeReady();
    await h.seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'hello'));

    h.events.emit(const TuiHookAcknowledged(deliveryId: 'stale'));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(signals.whereType<PromptAcknowledgedSignal>(), isEmpty);

    h.events.emit(const TuiHookAcknowledged(deliveryId: 'd1'));
    expect(signals.whereType<PromptAcknowledgedSignal>().single.deliveryId, 'd1');
    await sub.cancel();
    await h.seat.close();
    await h.events.close();
  });

  test('hook-only mode fails an idle turn that never received the hook', () async {
    final h = _Harness();
    final signals = <SeatSignal>[];
    final sub = h.seat.signals.listen(signals.add);
    await h.becomeReady();
    await h.seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'hello'));

    h.events.emit(const TuiIdleObserved(deliveryId: 'd1'));
    await Future<void>.delayed(const Duration(milliseconds: 5));

    final failure = signals.whereType<TurnFailedSignal>().single;
    expect(failure.deliveryId, 'd1');
    expect(failure.message, contains('authoritative submit hook'));
    expect(signals.whereType<TurnCompletedSignal>(), isEmpty);
    await sub.cancel();
    await h.seat.close();
    await h.events.close();
  });

  test('a native cancel event maps to TurnCancelledSignal', () async {
    final h = _Harness();
    final signals = <SeatSignal>[];
    final sub = h.seat.signals.listen(signals.add);
    await h.becomeReady();
    await h.seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'hello'));

    h.events.emit(const TuiTurnCancelled(deliveryId: 'd1'));
    await Future<void>.delayed(const Duration(milliseconds: 5));

    expect(signals.whereType<TurnCancelledSignal>().single.deliveryId, 'd1');
    await sub.cancel();
    await h.seat.close();
    await h.events.close();
  });

  test('local cancel writes the interrupt plan and drains the next submission', () async {
    final h = _Harness(
      interruptPlan: const TuiInterruptPlan(
        steps: ['\x1b', '\x03'],
        gapBetweenSteps: Duration(milliseconds: 1),
      ),
    );
    final signals = <SeatSignal>[];
    final sub = h.seat.signals.listen(signals.add);
    await h.becomeReady();
    await h.seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'first'));
    h.events.emit(const TuiHookAcknowledged(deliveryId: 'd1'));
    await h.seat.submit(const SeatSubmission(deliveryId: 'd2', text: 'second'));

    await h.seat.cancel(const SeatCancelRequest(deliveryId: 'd1'));
    await _waitFor(() => h.pasteCount == 2);

    expect(signals.whereType<TurnCancelledSignal>().single.deliveryId, 'd1');
    final texts = h.channel.written.map((bytes) => utf8.decode(bytes)).toList();
    expect(texts, contains('\x1b'));
    expect(texts, contains('\x03'));
    expect(texts.indexOf('\x1b'), lessThan(texts.indexOf('\x03')));

    h.events.emit(const TuiHookAcknowledged(deliveryId: 'd2'));
    h.events.emit(const TuiIdleObserved(deliveryId: 'd2'));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(signals.whereType<TurnCompletedSignal>().single.deliveryId, 'd2');
    await sub.cancel();
    await h.seat.close();
    await h.events.close();
  });

  test('hook arriving during CR polling closes the fence before any retry', () async {
    final h = _Harness();
    var hookSent = false;
    h.surface.onPaintWait = () async {
      if (h.crCount > 0 && !hookSent) {
        hookSent = true;
        h.events.emit(const TuiHookAcknowledged(deliveryId: 'd1'));
      }
    };
    final signals = <SeatSignal>[];
    final sub = h.seat.signals.listen(signals.add);
    await h.becomeReady();
    await h.seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'hello'));
    await _waitFor(() => hookSent);
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(h.crCount, 1);
    expect(signals.whereType<PromptAcknowledgedSignal>(), hasLength(1));
    await sub.cancel();
    await h.seat.close();
    await h.events.close();
  });

  test('a controlled process-exit event maps to SeatClosedSignal', () async {
    final h = _Harness();
    final closed = h.seat.signals.firstWhere((signal) => signal is SeatClosedSignal);

    h.events.emit(const TuiProcessExited(exitCode: 9));

    expect(await closed, isA<SeatClosedSignal>());
    await h.seat.close();
    await h.events.close();
  });

  test('respond fails explicitly instead of silently dropping an interaction', () async {
    final h = _Harness();
    await h.becomeReady();

    expect(
      () => h.seat.respond(
        const SeatInteractionResponse(
          interactionId: 'question-1',
          payload: {'optionId': 'yes'},
        ),
      ),
      throwsUnsupportedError,
    );
    await h.seat.close();
    await h.events.close();
  });
}

final class _Harness {
  _Harness({TuiInterruptPlan interruptPlan = const TuiInterruptPlan(steps: ['\x03'])})
    : channel = InMemoryByteChannel(),
      surface = ScriptedTuiSurface.fromRows(['> ready'], cursorRow: 0),
      events = ControlledTuiProtocolEvents() {
    seat = TuiSeatChannel(
      byteChannel: channel,
      surface: surface,
      protocolEvents: events.stream,
      config: TuiProtocolConfig(
        timing: TuiAutomationTiming.controlledTiming,
        bootQuietAfter: Duration.zero,
        readinessPollInterval: const Duration(milliseconds: 1),
        crAckConfig: const TuiCrAckConfig(hookSubmitAck: true),
        interruptPlan: interruptPlan,
      ),
    );
  }

  final InMemoryByteChannel channel;
  final ScriptedTuiSurface surface;
  final ControlledTuiProtocolEvents events;
  late final TuiSeatChannel seat;

  int get pasteCount => channel.written
      .where((bytes) => utf8.decode(bytes).startsWith('\x1b[200~'))
      .length;
  int get crCount => channel.written
      .where((bytes) => utf8.decode(bytes) == '\r')
      .length;

  Future<void> becomeReady() async {
    final ready = seat.signals.firstWhere((signal) => signal is SeatReadySignal);
    channel.emitStdout(utf8.encode('ready\n'));
    surface.show(['> hello'], cursorRow: 0);
    await ready;
  }
}

Future<void> _waitFor(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 1));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(predicate(), isTrue);
}
```

- [x] **Step 2: Write the composition test**

`client/packages/teampilot-agent-tui/test/tui_seat_composition_test.dart`:

```dart
import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

import 'support/controlled_tui_protocol_events.dart';
import 'support/scripted_tui_surface.dart';

void main() {
  test('composite connector TUI driver and seat runtime complete a prompt', () async {
    final channel = InMemoryByteChannel();
    final surface = ScriptedTuiSurface.fromRows(['> ready'], cursorRow: 0);
    final events = ControlledTuiProtocolEvents();
    final connector = CompositeSeatConnector(
      transport: _SingleTransport(channel),
      driver: TuiProtocolDriver(
        config: const TuiProtocolConfig(
          timing: TuiAutomationTiming.controlledTiming,
          bootQuietAfter: Duration.zero,
          readinessPollInterval: Duration(milliseconds: 1),
          crAckConfig: TuiCrAckConfig(hookSubmitAck: true),
        ),
        surfaceFactory: (_) => surface,
        eventsFactory: (_) => events.stream,
      ),
      launchSpecResolver: const _Resolver(),
    );
    final seat = SeatRuntime(
      binding: _binding,
      seat: const SeatRef(sessionId: 's', memberId: 'm'),
      connector: connector,
      recovery: _Recovery(),
      logger: _Logger(),
      idGenerator: () => 'generated',
    );
    addTearDown(() async {
      await seat.close();
      await events.close();
    });

    await seat.start();
    final ready = _waitForSnapshot(
      seat,
      (snapshot) => snapshot.lifecycle == SeatLifecycleState.ready,
    );
    channel.emitStdout(utf8.encode('ready\n'));
    surface.show(['> ready'], cursorRow: 0);
    await ready;

    surface.show(['> hello'], cursorRow: 0);
    final receiptFuture = seat.submitPrompt(
      const PromptRequest(
        seat: SeatRef(sessionId: 's', memberId: 'm'),
        text: 'hello',
        idempotencyKey: 'd1',
      ),
    );
    await _waitFor(
      () => channel.written.any(
        (bytes) => utf8.decode(bytes).startsWith('\x1b[200~hello'),
      ),
    );
    events.emit(const TuiHookAcknowledged(deliveryId: 'd1'));
    events.emit(const TuiIdleObserved(deliveryId: 'd1'));
    final receipt = await receiptFuture;

    expect(receipt.state, PromptDeliveryState.completed);
    expect(seat.snapshot.turn, TurnState.completed);
    expect(seat.snapshot.lifecycle, SeatLifecycleState.ready);
    expect(seat.snapshot.binding.protocol, AgentProtocol.tui);
  });
}

final _binding = SeatBinding(
  agentId: const AgentId('fake'),
  environment: const EnvironmentRevision(planeId: 'home', revision: 1),
  workTarget: const WorkTargetRef(id: 'local'),
  protocol: AgentProtocol.tui,
  transport: ExecutionTransport.localPty,
  launchPlanDigest: 'digest',
  securityPolicy: LaunchSecurityPolicy.fullAccess,
);

Future<void> _waitForSnapshot(
  SeatRuntime seat,
  bool Function(SeatSnapshot snapshot) predicate,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 1));
  while (!predicate(seat.snapshot) && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(predicate(seat.snapshot), isTrue);
}

Future<void> _waitFor(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 1));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(predicate(), isTrue);
}

final class _SingleTransport implements ByteTransport {
  _SingleTransport(this.channel);

  final ByteChannel channel;

  @override
  Future<ByteChannel> open(TransportLaunchSpec spec) async => channel;
}

final class _Resolver implements SeatLaunchSpecResolver {
  const _Resolver();

  @override
  TransportLaunchSpec resolve(SeatBinding binding) =>
      const TransportLaunchSpec(
        executable: 'fake',
        arguments: ['--tui'],
        environment: {},
        workingDirectory: '/work',
      );
}

final class _Recovery implements SeatRecoveryHandler {
  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async => SeatRecoveryOutcome.recovered;
}

final class _Logger implements AgentRuntimeLogger {
  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}
```

- [x] **Step 3: Run the behavior and composition tests**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_seat_channel_behavior_test.dart test/tui_seat_composition_test.dart
```

Expected: `All tests passed!` with 8 tests. A failure blocks this task's commit; use systematic debugging and preserve every assertion rather than weakening it or adding a fallback.

- [x] **Step 4: Format, analyze, and rerun**

```bash
cd client/packages/teampilot-agent-tui && dart format lib test
cd client/packages/teampilot-agent-tui && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui test/tui_seat_channel_behavior_test.dart test/tui_seat_composition_test.dart
```

Expected: `No issues found!` and `All tests passed!` with 8 tests.

- [x] **Step 5: Run the complete package suite and purity gate**

```bash
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui
```

Expected: `No issues found!` from the preceding analyze and `All tests passed!` with 139 tests, including the 4 purity/file-size/config-boundary tests.

- [x] **Step 6: Commit**

```bash
git add client/packages/teampilot-agent-tui
git commit -m "test(agent-tui): cover seat fences cancel exit and composition"
```

Expected: one commit; the in-memory composition reaches `PromptDeliveryState.completed` and `TurnState.completed` without a PTY, Flutter binding, or production traffic switch.

---

### Task 9: Run final package/app verification, record real results, and update the program index

**Files:**
- Modify: `docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md:18-59`
- Modify: `docs/superpowers/plans/2026-11-25-tui-driver-migration-plan.md`

**Interfaces:**
- Consumes: all Task 1–8 commits and outputs.
- Produces: a clean worktree, one recorded package/app analyze result, one recorded full-suite result, actual Task 1–8 SHAs, and a program index that marks Plan 5A complete while leaving Plan 5B headless and production migration pending.

- [x] **Step 1: Verify the committed scope**

```bash
for sha in $(git log --format='%H' --grep='feat(agent-tui):\|test(agent-tui):'); do
  git diff-tree --no-commit-id --name-only -r "$sha"
done | sort -u
git diff --check
git status --short
```

Expected: the unique path list contains only `client/packages/teampilot-agent-tui/**`, `.github/workflows/client-verify.yml`, and the two plan/index documents. It contains no `client/lib/**`, `client/pubspec.yaml`, `client/pubspec.lock`, contracts, runtime, ACP, agent package, or app composition file. `git diff --check` prints nothing and `git status --short` is empty before verification.

- [x] **Step 2: Run package format, analyze, and the complete package suite**

```bash
cd client/packages/teampilot-agent-tui && dart format --output=none --set-exit-if-changed lib test
cd client/packages/teampilot-agent-tui && dart analyze
cd client && dart run tool/run_tests.dart --package packages/teampilot-agent-tui
```

Expected: format exit code 0 with `0 changed`; analyze prints `No issues found!`; the runner prints `All tests passed!` with 139 tests. Record the actual final count if a Task 8 review fix added a test.

- [x] **Step 3: Run app analyze exactly once**

```bash
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```

Expected: exit code 0 and zero errors. Existing info/warning noise is allowed; record the actual issue breakdown rather than assuming the Plan 4 count.

- [x] **Step 4: Run the full suite exactly once**

```bash
set -o pipefail
cd client && dart run tool/run_tests.dart 2>&1 | tee /tmp/opencode/tui-driver-full-suite.log
```

Expected: exit code 0 and a final summary containing `All tests passed!`. Wait for the command to finish, then record the exact passed/skipped count and elapsed time from the final summary. Do not use `--reuse`, `--no-wait`, background execution, or a second full-suite run.

- [x] **Step 5: Update the program index**

Replace the Plan 5 row in `docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md` with:

```markdown
| 5 | TUI / Headless Drivers | TUI full-screen 与 headless one-shot driver 接入同一 SeatRuntime | 3、4 | TUI: `2026-11-25-tui-driver-migration-plan.md`；Headless: Plan 5A 验收后创建 |
```

Replace the `## 当前状态` section with:

```markdown
## 当前状态

- Plan 1 已完成：Agent Kernel / Manifest / Registry。
- Plan 2 已完成：Runtime Core / Seat State Machines。
- Plan 3 已完成：Protocol / Transport Contracts。
- Plan 4 已完成：ACP Driver Migration。
- Plan 5A 已完成：Pure-Dart TUI Driver Migration。新增 `teampilot-agent-tui`，实现 `ProtocolDriver.attach(ByteChannel, ProtocolSessionContext)`、pure `TuiSurface`、full-screen paste/submit/ACK、readiness/dwell、activity、queue fences、hook/idle/cancel/exit 信号，以及 `CompositeSeatConnector + TuiProtocolDriver + SeatRuntime` 内存组合测试；未切换 app 生产流量，未删除 legacy TUI。
- 下一入口：Plan 5B Headless Driver Migration，复用同一 `SeatChannel` / `SeatRuntime`，不新增并行 runtime。
- Launch/Resource/Apply plan 在 driver 迁移完成后执行。
```

- [x] **Step 6: Append the real execution record to this plan**

Collect the actual commit list:

```bash
git log --format='%H %s' --grep='feat(agent-tui):\|test(agent-tui):'
```

Append a `## Execution Record` section to this plan containing:

- Actual execution date and execution root.
- The eight full Task 1–8 commit SHAs and their exact subjects from the command above.
- Package format exit code and changed-file count.
- Package analyze exit code and exact summary.
- Package test exit code, exact final summary, and passed/skipped count.
- App analyze exit code, exact error count, and actual info/warning counts.
- Full-suite command, exit code, exact final summary, passed/skipped count, elapsed time, and `/tmp/opencode/tui-driver-full-suite.log`.
- Any review fix or rerun with its reason and real output. If there was no rerun, state that package tests, app analyze, and the full suite each ran exactly once in this task.

Write only observed values. Do not leave blank table cells, template markers, or predicted numbers in the committed record.

- [x] **Step 7: Recheck formatting, scope, and cleanliness**

```bash
git diff --check
git status --short
git diff --name-only
```

Expected: `git diff --check` prints nothing. The only unstaged files are the program index and this plan. No package source, `client/lib/**`, or `client/pubspec.yaml` appears.

- [x] **Step 8: Commit the verification record**

```bash
git add docs/superpowers/plans/2026-11-25-agent-execution-runtime-program.md docs/superpowers/plans/2026-11-25-tui-driver-migration-plan.md
git commit -m "docs: record pure Dart TUI driver verification"
```

Expected: one commit containing only the two documents.

- [x] **Step 9: Confirm the final clean state**

```bash
git status --short
git log -10 --format='%H %s'
```

Expected: `git status --short` prints nothing. The log contains the eight Task 1–8 commits followed by the verification-record commit, and no app production code was changed.

---

## Plan Self-Review

### Spec coverage

| Requirement | Plan coverage |
|---|---|
| Design §9 protocol/transport orthogonality and real `ProtocolDriver.attach(ByteChannel, ProtocolSessionContext)` | Task 7 implements the exact seam; Task 8 proves it through `CompositeSeatConnector`. |
| Design §11 TUI prompt maps to paste/stage/submit/ACK and acceptance is distinct from completion | Tasks 3 and 6 implement staging/pasted/awaiting ACK; Task 7 maps ACK/start/completion to separate `SeatSignal`s; Task 8 proves receipt completion. |
| Pure `TuiSurface` and typed `TuiProtocolEvent` stream | Task 1 defines both; Task 7 feeds bytes and consumes hook/idle/cancel/exit events. |
| Port needle, pure grid probes, readiness/dwell, activity, queue, paste writer, and ACK automation | Tasks 2–6 port each behavior and its relevant pure tests. |
| Split the 851-line automation file | Task 6 separates outcome, paste probe, CR ACK, and orchestration; Task 1 and Task 6 enforce a 600-line maximum. |
| Protocol-only config with CR ACK, readiness, timing, paste settle, interrupt plan, and mention popup | Task 1 defines `TuiProtocolConfig`; no identity, target, transport, channel, or stream is present. |
| Early signals, readiness gate, paste latch, baseline, hook authority, CR retry, queue fences, ACK/completion/cancel/exit mapping | Tasks 3, 5–8 implement and test each invariant. |
| In-memory channel, scripted surface, controlled event stream, one runtime composition test | Tasks 1, 6–8 use only these fakes; no PTY/Flutter/SSH test exists. |
| CI analyze/test and purity gate | Task 1 adds CI and the gate; Tasks 4, 6–8 rerun the gate; Task 9 performs final verification. |
| No contracts/app/runtime production changes, no traffic switch, no legacy deletion | Global Constraints and Task 9's committed-scope check enforce this. |
| Exact task commits and real final results | Every task has one commit command; Task 9 records observed SHAs, analyze output, and the single full-suite summary. |

### Scope audit

- Product code is confined to `client/packages/teampilot-agent-tui`.
- `.github/workflows/client-verify.yml` is modified only for package analyze/test entries.
- The only other modified files are the program index and this plan.
- No `client/lib/**`, `client/pubspec.yaml`, contracts, runtime, ACP, agent package, app registry, or composition root is modified.
- The host implementation of `TuiSurface`, host hook/idle event binding, production transport adapters, and the production traffic switch are deliberately outside Plan 5A.

### Placeholder scan

The completed plan was scanned for deferred-content markers, vague error-handling instructions, cross-task copy shortcuts, and empty templates; no matches remain. All test and implementation steps contain executable Dart, exact transformation scripts, or exact shell commands.

### Type consistency

- `TuiSurface.sync()` is consistently `Future<void> sync()` in the interface, scripted fake, probes, CR ACK, automation, and seat channel; every production call awaits it.
- `TuiProtocolDriver.attach` consistently takes `ByteChannel` and `ProtocolSessionContext` and returns `Future<SeatChannel>`.
- `TuiSeatChannel` consistently consumes `Stream<TuiProtocolEvent>` and implements all five `SeatChannel` members.
- `TuiDeliveryOutcome`, `TuiSubmissionOutcome`, and `SeatSubmissionStatus` remain distinct and are mapped only at their owning boundaries.
- `TuiCrAckConfig`, `TuiInputReadiness`, `TuiAutomationTiming`, `TuiInterruptPlan`, and `TuiProtocolConfig` names and fields match across Tasks 1–8.
- Planned test arithmetic was `8 + 48 + 19 + 29 + 7 + 12 + 8 + 8 = 139` tests, including four purity/file-size/config-boundary tests. The actual final package count was 144 after preserving the additional Task 5 queue test and all 16 Task 6 automation tests.

### Deliberate limits and concerns

- Plan 5A defines the pure surface seam but does not implement the host Alacritty adapter; production composition remains a later slice.
- TUI native-session resume is not part of the legacy pure logic being migrated. The driver fails explicitly when `ProtocolSessionContext.nativeSession` is non-null rather than silently ignoring it.
- Hook and idle observations enter through the host-controlled `TuiProtocolEvent` stream. Plan 5A ports the activity tracker and uses it for boot readiness, but it does not invent a second idle authority or duplicate host lifecycle observation.
- These limits do not block the package, purity gate, or in-memory runtime composition required by Plan 5A; they must be resolved before any production traffic switch.

---

## Execution Record

- Execution date: 2026-11-26.
- Execution root: `/home/hhoa/git/hhoa/teampilot/.codebuddy/worktrees/cli-agent-packages-1a`.
- Scope check: the eight Task 1–8 commits touch only `client/packages/teampilot-agent-tui/**` and `.github/workflows/client-verify.yml`; `git diff --check` printed nothing and the worktree was clean before final verification.

### Task 1–8 commits

| Task | Commit | Subject |
|---|---|---|
| 1 | `14c4a5aef8b9747e6a42fb6e88e5bfea4e209421` | `feat(agent-tui): scaffold pure Dart TUI driver package` |
| 2 | `f21dd8fbf6d4395a81401137672faf16dbc0e0c3` | `feat(agent-tui): port pure needle grid and readiness probes` |
| 3 | `e1b878290eb4984c9a5c755fcce7dd5ee7536f4d` | `feat(agent-tui): port submission machine and ACK retry guards` |
| 4 | `7ecfa07abf56813bc80773813174e911538bfca0` | `feat(agent-tui): port pure activity and boot readiness tracker` |
| 5 | `3ca0f515c13853f03ec3eefe38ab387bc3b58a77` | `feat(agent-tui): add fenced bracketed paste byte writer` |
| 6 | `a2c8673aaf36486d49b60b76426c087d8f6b86bf` | `feat(agent-tui): port paste probing CR ACK and automation` |
| 7 | `8bd3f4df4b232ca5a449645a282929b265d5767e` | `feat(agent-tui): implement protocol driver and seat channel seam` |
| 8 | `203185f49863f190f56b918fdb8b1a1ce888cb17` | `test(agent-tui): cover seat fences cancel exit and composition` |

### Final verification

| Check | Command | Observed result |
|---|---|---|
| Package format | `dart format --output=none --set-exit-if-changed lib test` | Exit 0; `Formatted 38 files (0 changed)`. |
| Package analyze | `dart analyze` | Exit 0; `No issues found!`. |
| Package suite | `dart run tool/run_tests.dart --package packages/teampilot-agent-tui` | Exit 0; `00:03 +144: All tests passed!`; 144 passed, 0 skipped. |
| App analyze | `flutter analyze --no-fatal-infos --no-fatal-warnings` | Exit 0; 0 errors, 116 warnings, 412 infos; `528 issues found. (ran in 9.4s)`. |
| Full suite | `set -o pipefail; dart run tool/run_tests.dart 2>&1 \| tee /tmp/opencode/tui-driver-full-suite.log` | Exit 0; `10:13 +12974 ~2: All tests passed!`; 12,974 passed, 2 skipped; elapsed 10:13. |

Full-suite log: `/tmp/opencode/tui-driver-full-suite.log`.

### Implementation corrections and reruns

- Task 6 added the `tui_screen_probe.dart` import omitted from the plan example. The first automation run exposed three behavior failures: zero-duration hook ACK expired before the first CR in two tests, and anchored CR retries stopped one attempt early in one test. After correcting the first-CR/expiry boundary and retry-budget consumption, the named suite reported `00:02 +16: All tests passed!`.
- Task 7 used `TuiAutomation.continueSubmission` with the already-created submission machine instead of leaving that machine unused; the named suite reported `00:00 +8: All tests passed!`.
- Task 8's stale-hook test initially asserted before the asynchronous broadcast signal was delivered. The test now awaits one event-loop turn without weakening the stale-ID assertion; the named suite reported `00:00 +8: All tests passed!` and the complete package suite reported `00:03 +144: All tests passed!`.
- In Task 9, package tests, app analyze, and the full suite each ran exactly once. The full-suite invocation exceeded the tool's 10-minute foreground limit and continued as the same background process; it completed once with exit code 0 and was not rerun.
