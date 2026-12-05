# Landing Optimistic Navigation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Tapping send on the mobile workspace landing must open the new chat tab immediately — with the user bubble already visible — while readiness probing, persistence, connect, and delivery continue after navigation.

**Architecture:** Navigation is moved to the first synchronous moment after the coordinator stages the provisional session. The landing compose stops awaiting remote CLI probes and instead hands the connect pipeline a `PreConnectCheck` closure; the connect executor runs that closure after the tab is surfaced, before any remote prepare step, and reports a blocked launch with a new `markLaunchBlocked` port (the tab stays, the error card shows, nothing is rolled back). Readiness probes get a short-TTL cache and run concurrently, landing-draft writes become write-behind with a strict per-workspace ordering chain, and the landing prompt bubble is published at staging time.

**Tech Stack:** Flutter/Dart, flutter_bloc + mocktail + flutter_test, `fake_async` for debounce tests, existing `SessionLaunchCoordinator` / `SessionConnectExecutor` / `WorkspaceLandingLaunchGate` ports.

## Global Constraints

- Never run `flutter test` directly. Always `cd client && dart run tool/run_tests.dart <paths/options>`.
- Inner loop is `cd client && flutter analyze`; run only the test files covering the change unless the change is cross-cutting (this plan's final task runs the full suite once).
- Diagnostics through `AppLogger` (`appLogger`), never `print`. User-facing errors through l10n.
- No new l10n strings are required; reuse `l10n.expert.hubNotFound` and `landingLaunchBlockMessage(...)`.
- Do not commit `client/google_fonts/`.
- Keep `services/chat/` directory naming rules; new port methods live on the existing port interfaces.
- Tests that need the home plane use `setUpTestAppStorage()` / `tearDownTestAppStorage()` from `client/test/support/post_frame_test_harness.dart`.
- Commit after every task with the message given in the task.

---

## File Structure

**Created**

| File | Responsibility |
|------|----------------|
| `client/lib/services/chat/launch/connect/pre_connect_check.dart` | `PreConnectCheck` typedef shared by requests, connect pipeline, and pages |
| `client/lib/services/chat/conversation/compose/compose_draft_write_queue.dart` | Debounced, coalescing, per-key ordered write queue for compose drafts |
| `client/test/pages/home_workspace/workspace/unbound_compose_instant_submit_test.dart` | Widget test: send fires `onSubmit` without awaiting a hanging readiness probe |
| `client/test/services/chat/conversation/compose/compose_draft_write_queue_test.dart` | `fake_async` unit tests for the write queue |

**Modified**

| File | Change |
|------|--------|
| `client/lib/services/chat/launch/pre_send/workspace_landing_launch_gate.dart` | TTL probe cache (injectable clock), concurrent probing |
| `client/lib/services/chat/session/session_create_request.dart` | `preConnectCheck` field |
| `client/lib/services/chat/session/session_open_request.dart` | `preConnectCheck` field + `withSession` copy |
| `client/lib/services/chat/launch/session/session_launch_coordinator.dart` | forward `preConnectCheck` create → open |
| `client/lib/services/chat/launch/connect/session_connect_executor.dart` | port method `markLaunchBlocked`, run check before persist |
| `client/lib/services/chat/launch/session_launch_service.dart` | implement `markLaunchBlocked` |
| `client/lib/pages/home_workspace/workspace/unbound_compose_body.dart` | build closure instead of awaiting gate; queue draft writes; flush on dispose |
| `client/lib/pages/home_workspace/workspace/workspace_chat_pane.dart` | submitter typedef + `_submit` chain + bubble at staging + restore on failure |
| `client/lib/pages/home_workspace/workspace/workspace_session_actions.dart` | stage-first ordering, sync session lookup, lazy expert check |
| `client/lib/services/selection_ai/selection_ask_ai.dart` | forward the optional check |
| `client/lib/services/chat/conversation/compose/compose_draft_cache.dart` | `queueLanding` / `flushLanding`, ordered `clearLandingPersistent` |
| `client/lib/services/cli/acp_adapter_discovery.dart` | `locateRemoteCli(cli, run:)` |
| `client/lib/services/remote/remote_cli_readiness.dart` | use `locateRemoteCli` |
| `client/test/services/chat/launch/workspace_landing_launch_gate_test.dart` | per-test gate + cache/concurrency tests |
| `client/test/services/chat/launch/session_connect_executor_test.dart` | fake `markLaunchBlocked` + pre-connect tests |
| `client/test/pages/home_workspace/workspace/workspace_landing_prompt_delivery_test.dart` | abort-on-connect-failure test |
| `client/test/pages/home_workspace/workspace/workspace_chat_pane_submit_test.dart` | bubble-at-staging + restore-on-failure tests |
| `client/test/services/chat/conversation/compose/compose_draft_cache_test.dart` | queue integration tests |
| `client/test/services/cli/acp_adapter_discovery_test.dart` | `locateRemoteCli` test |

---

### Task 1: Cache and parallelize landing readiness probes

**Files:**
- Modify: `client/lib/services/chat/launch/pre_send/workspace_landing_launch_gate.dart:100-118, 381-400`
- Test: `client/test/services/chat/launch/workspace_landing_launch_gate_test.dart:21-28`

**Interfaces:**
- Consumes: `RemoteCliReadinessService.probe({required RuntimeTarget target, required CliTool cli, CliBinaryKind kind})`, `RemoteCliRequirement.cacheKey`
- Produces: `WorkspaceLandingLaunchGate({Duration remoteProbeTtl = const Duration(seconds: 60), DateTime Function()? clock})`; cached-and-parallel `_probeRemoteCliRequirements`; `@visibleForTesting void clearRemoteProbeCache()`

- [ ] **Step 1: Restructure the shared gate so tests cannot leak cache state**

Replace the top of `main()` in `workspace_landing_launch_gate_test.dart`:

```dart
void main() {
  late WorkspaceLandingLaunchGate gate;

  setUp(() {
    gate = WorkspaceLandingLaunchGate(
      storage: HomeStorage.forTesting(
        filesystem: InMemoryFilesystem(),
        paths: AppPaths('/test-home'),
      ),
      teamConfigValidator: _AlwaysValidTeamConfigValidator(),
    );
  });
```

- [ ] **Step 2: Write the failing cache/concurrency tests**

Append a new group inside `main()` (after the `asyncRemoteCliBlockForSimple` group). `_FakeRemoteCliReadiness` already exists at the bottom of the file.

```dart
  group('WorkspaceLandingLaunchGate readiness probe cache', () {
    const sshTarget = RuntimeTarget(
      id: 'ssh:host-a',
      label: 'Remote',
      kind: RuntimeKind.ssh,
      sshProfileId: 'host-a',
    );
    final workspace = Workspace(
      workspaceId: 'ws-1',
      folders: const [
        WorkspaceFolder(path: '/remote', targetId: 'ssh:host-a'),
      ],
      createdAt: 1,
    );

    WorkspaceLandingLaunchGate cachedGate({
      required DateTime Function() clock,
    }) => WorkspaceLandingLaunchGate(
      storage: HomeStorage.forTesting(
        filesystem: InMemoryFilesystem(),
        paths: AppPaths('/test-home'),
      ),
      teamConfigValidator: _AlwaysValidTeamConfigValidator(),
      clock: clock,
    );

    Future<WorkspaceLandingLaunchBlock?> run(
      WorkspaceLandingLaunchGate gate,
      RemoteCliReadinessService readiness,
    ) => gate.asyncRemoteCliBlockForSimple(
      workspace: workspace,
      draft: const LandingLaunchContext(
        isPersonal: true,
        acp: true,
        cli: CliTool.claude,
      ),
      projectFolderPath: '/remote',
      globalPresets: const [],
      selectableTargets: const [sshTarget],
      readiness: readiness,
      home: RuntimeTarget.local(),
    );

    test('caches a Ready answer for the TTL and re-probes after it', () async {
      var now = DateTime.utc(2026, 1, 1);
      var calls = 0;
      final gate = cachedGate(clock: () => now);
      final readiness = _FakeRemoteCliReadiness(
        onProbe: (target, cli, kind) async {
          calls++;
          return RemoteCliReady(
            targetId: target.id,
            cli: cli,
            path: '/bin/${cli.value}-${kind.name}',
          );
        },
      );

      expect(await run(gate, readiness), isNull);
      expect(calls, 2, reason: 'claude CLI + claude ACP adapter');

      expect(await run(gate, readiness), isNull);
      expect(calls, 2, reason: 'both answers served from the cache');

      now = now.add(const Duration(seconds: 61));
      expect(await run(gate, readiness), isNull);
      expect(calls, 4, reason: 'expired entries re-probe');
    });

    test('caches Missing answers so repeat submits block without a probe',
        () async {
      var calls = 0;
      final gate = cachedGate(clock: () => DateTime.utc(2026, 1, 1));
      final readiness = _FakeRemoteCliReadiness(
        onProbe: (target, cli, kind) async {
          calls++;
          return RemoteCliMissing(targetId: target.id, cli: cli);
        },
      );

      expect(await run(gate, readiness), isA<RemoteCliMissingLaunchBlock>());
      expect(await run(gate, readiness), isA<RemoteCliMissingLaunchBlock>());
      expect(calls, 2);
    });

    test('never caches transport failures', () async {
      var calls = 0;
      final gate = cachedGate(clock: () => DateTime.utc(2026, 1, 1));
      final readiness = _FakeRemoteCliReadiness(
        onProbe: (target, cli, kind) async {
          calls++;
          return RemoteCliFailed(
            targetId: target.id,
            cli: cli,
            message: 'keepalive timeout',
          );
        },
      );

      expect(await run(gate, readiness), isA<RemoteCliMissingLaunchBlock>());
      expect(await run(gate, readiness), isA<RemoteCliMissingLaunchBlock>());
      expect(calls, 4);
    });

    test('probes every requirement concurrently', () async {
      var inFlight = 0;
      var maxInFlight = 0;
      final gate = cachedGate(clock: () => DateTime.utc(2026, 1, 1));
      final readiness = _FakeRemoteCliReadiness(
        onProbe: (target, cli, kind) async {
          inFlight++;
          if (inFlight > maxInFlight) maxInFlight = inFlight;
          await Future<void>.delayed(const Duration(milliseconds: 1));
          inFlight--;
          return RemoteCliReady(targetId: target.id, cli: cli, path: '/bin/x');
        },
      );

      expect(await run(gate, readiness), isNull);
      expect(maxInFlight, 2);
    });
  });
```

- [ ] **Step 3: Run the new tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/launch/workspace_landing_launch_gate_test.dart`
Expected: compile failure (`clock` is not a named parameter of `WorkspaceLandingLaunchGate`).

- [ ] **Step 4: Implement the cache and concurrent probing**

In `workspace_landing_launch_gate.dart`, extend the constructor and fields:

```dart
  WorkspaceLandingLaunchGate({
    TeamConfigLaunchValidator? teamConfigValidator,
    required HomeStorage storage,
    LocalBinaryKnown? localBinaryKnown,
    MemberAcpSeed? memberAcpSeed,
    RuntimeTarget Function()? homeTargetResolver,
    Duration remoteProbeTtl = const Duration(seconds: 60),
    DateTime Function()? clock,
  }) : _storage = storage,
       _localBinaryKnown = localBinaryKnown,
       _memberAcpSeed = memberAcpSeed,
       _homeTargetResolver = homeTargetResolver,
       _remoteProbeTtl = remoteProbeTtl,
       _clock = clock ?? DateTime.now,
       _teamConfigValidator =
           teamConfigValidator ?? TeamConfigLaunchValidator(storage: storage);

  final HomeStorage _storage;
  final LocalBinaryKnown? _localBinaryKnown;
  final MemberAcpSeed? _memberAcpSeed;
  final RuntimeTarget Function()? _homeTargetResolver;
  final Duration _remoteProbeTtl;
  final DateTime Function() _clock;
  final Map<String, _CachedRemoteProbe> _remoteProbeCache = {};
  final TeamConfigLaunchValidator _teamConfigValidator;

  @visibleForTesting
  void clearRemoteProbeCache() => _remoteProbeCache.clear();
```

Replace `_probeRemoteCliRequirements` with:

```dart
  Future<WorkspaceLandingLaunchBlock?> _probeRemoteCliRequirements(
    List<RemoteCliRequirement> requirements,
    RemoteCliReadinessService readiness,
  ) async {
    if (requirements.isEmpty) return null;

    final results = await Future.wait(
      requirements.map((requirement) => _probeRequirement(requirement, readiness)),
    );
    final missing = <RemoteCliRequirement>[
      for (var i = 0; i < requirements.length; i++)
        if (results[i] is RemoteCliMissing || results[i] is RemoteCliFailed)
          requirements[i],
    ];
    if (missing.isEmpty) return null;
    return RemoteCliMissingLaunchBlock(missing);
  }

  Future<RemoteCliReadiness> _probeRequirement(
    RemoteCliRequirement requirement,
    RemoteCliReadinessService readiness,
  ) async {
    final cached = _remoteProbeCache[requirement.cacheKey];
    if (cached != null &&
        _clock().difference(cached.at) < _remoteProbeTtl) {
      return cached.result;
    }
    final result = await readiness.probe(
      target: requirement.target,
      cli: requirement.cli,
      kind: requirement.kind,
    );
    // Transport failures are transient; only definitive answers are cached.
    if (result is RemoteCliReady || result is RemoteCliMissing) {
      _remoteProbeCache[requirement.cacheKey] = _CachedRemoteProbe(
        result,
        _clock(),
      );
    }
    return result;
  }
```

Add the private class at the end of the file:

```dart
class _CachedRemoteProbe {
  const _CachedRemoteProbe(this.result, this.at);

  final RemoteCliReadiness result;
  final DateTime at;
}
```

Add `import 'package:flutter/foundation.dart';` at the top if `@visibleForTesting` is not already resolvable (the file does not import Flutter today, so add it).

- [ ] **Step 5: Run the gate tests**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/launch/workspace_landing_launch_gate_test.dart`
Expected: PASS.

- [ ] **Step 6: Analyze and commit**

```bash
cd client && flutter analyze
git add client/lib/services/chat/launch/pre_send/workspace_landing_launch_gate.dart \
  client/test/services/chat/launch/workspace_landing_launch_gate_test.dart
git commit -m "perf(landing): cache and parallelize remote readiness probes"
```

---

### Task 2: Run a pre-connect check inside the connect pipeline

**Files:**
- Create: `client/lib/services/chat/launch/connect/pre_connect_check.dart`
- Modify: `client/lib/services/chat/session/session_create_request.dart:9-84`
- Modify: `client/lib/services/chat/session/session_open_request.dart:11-94`
- Modify: `client/lib/services/chat/launch/session/session_launch_coordinator.dart:217-241`
- Modify: `client/lib/services/chat/launch/connect/session_connect_executor.dart:19-105`
- Modify: `client/lib/services/chat/launch/session_launch_service.dart:456-478, 520-524`
- Test: `client/test/services/chat/launch/session_connect_executor_test.dart:29-56, 366-423, 433-541`

**Interfaces:**
- Produces: `typedef PreConnectCheck = Future<String?> Function();`
- Produces: `SessionCreateRequest.preConnectCheck`, `SessionOpenRequest.preConnectCheck`
- Produces: `SessionConnectPreparationPort.markLaunchBlocked(SessionConnectJob job, String message)`
- Consumes: `SessionLaunchService` host hooks `_h.memberMaterializer.markMemberReady(...)`, `_h.failSessionConnect(...)`

- [ ] **Step 1: Write the failing executor tests**

In `session_connect_executor_test.dart`, extend `_job(...)` with a `PreConnectCheck? preConnectCheck` parameter and pass it to the request:

```dart
SessionConnectJob _job({
  bool connectShell = true,
  bool propagateErrors = false,
  CliTool? cli,
  bool acp = false,
  bool simple = false,
  List<TeamMemberConfig>? members,
  String? sessionTeam,
  bool bindingAcp = false,
  PreConnectCheck? preConnectCheck,
}) {
  // ... existing body unchanged ...
  final request = SessionOpenRequest(
    session: session,
    workspace: workspace,
    team: team,
    member: member,
    preConnectCheck: preConnectCheck,
  );
  // ... existing return unchanged ...
}
```

Add the import:

```dart
import 'package:teampilot/services/chat/launch/connect/pre_connect_check.dart';
```

Add two tests after the first `executor persists, ...` test:

```dart
  test('pre-connect block runs before persist and never rolls back', () async {
    job = _job(
      preConnectCheck: () async {
        events.add('pre-connect');
        return 'Claude ACP adapter is missing';
      },
    );

    await executor.execute(job);

    expect(events, <String>['pre-connect']);
    expect(preparation.blockedMessages, <String>[
      'Claude ACP adapter is missing',
    ]);
    expect(preparation.failedMemberIds, isEmpty);
    expect(preparation.rollbackCalls, 0);
  });

  test('a passing pre-connect check falls through to persist', () async {
    job = _job(
      preConnectCheck: () async {
        events.add('pre-connect');
        return null;
      },
    );

    await executor.execute(job);

    expect(events.take(2), <String>['pre-connect', 'persist']);
    expect(preparation.blockedMessages, isEmpty);
  });
```

In `_FakePreparation`, add the field and override:

```dart
  final blockedMessages = <String>[];

  @override
  void markLaunchBlocked(SessionConnectJob job, String message) {
    events.add('mark-launch-blocked');
    blockedMessages.add(message);
    if (!materializationSettled.isCompleted) materializationSettled.complete();
  }
```

Note: `markLaunchBlocked` must NOT add to `events` before the block check in the first test, or the expected event list changes. Drop `events.add('mark-launch-blocked')` from the override — the assertion is on `blockedMessages` instead:

```dart
  @override
  void markLaunchBlocked(SessionConnectJob job, String message) {
    blockedMessages.add(message);
    if (!materializationSettled.isCompleted) materializationSettled.complete();
  }
```

- [ ] **Step 2: Run the executor tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/launch/session_connect_executor_test.dart`
Expected: compile failure (`preConnectCheck` is not a parameter of `SessionOpenRequest`).

- [ ] **Step 3: Create the typedef**

Create `client/lib/services/chat/launch/connect/pre_connect_check.dart`:

```dart
/// Runs once the session tab is already surfaced, before any remote prepare.
///
/// Returns a user-facing block message when the launch must stop, or `null`
/// to continue connecting. Implementations must be safe to run after the
/// landing UI has unmounted (capture cubits/l10n, never `BuildContext`).
typedef PreConnectCheck = Future<String?> Function();
```

- [ ] **Step 4: Plumb the check through the requests and coordinator**

`session_create_request.dart` — add the import and field:

```dart
import '../launch/connect/pre_connect_check.dart';
```

```dart
    this.preConnectCheck,
```

```dart
  /// Runs in the connect job after the tab is surfaced (remote gate probe).
  final PreConnectCheck? preConnectCheck;
```

`session_open_request.dart` — add the import, constructor arg, field, and the `withSession` copy:

```dart
import '../launch/connect/pre_connect_check.dart';
```

```dart
    this.preConnectCheck,
```

```dart
  /// Runs in the connect job after the tab is surfaced; see [PreConnectCheck].
  final PreConnectCheck? preConnectCheck;
```

```dart
      preConnectCheck: preConnectCheck,
```

inside `withSession`.

`session_launch_coordinator.dart` — in `createAndOpen`, add one line to the `SessionOpenRequest(...)`:

```dart
        preConnectCheck: request.preConnectCheck,
```

- [ ] **Step 5: Run the check in the executor and report a block**

In `session_connect_executor.dart`, add to `SessionConnectPreparationPort` after `markConnectFailed`:

```dart
  /// Settles a launch stopped by [SessionOpenRequest.preConnectCheck]: the tab
  /// stays visible with the launch error and nothing is rolled back.
  void markLaunchBlocked(SessionConnectJob job, String message);
```

In `execute`, after the first `isValid` check and before `persist`:

```dart
      if (!preparation.isValid(job)) return;
      final preConnectCheck = job.request.preConnectCheck;
      if (preConnectCheck != null) {
        final blockedMessage = await preConnectCheck();
        if (!preparation.isValid(job)) return;
        if (blockedMessage != null) {
          preparation.markLaunchBlocked(job, blockedMessage);
          return;
        }
      }
      activeSession = await preparation.persist(job);
```

- [ ] **Step 6: Implement the port in `SessionLaunchService`**

In `session_launch_service.dart` (class `SessionLaunchService`, which implements the preparation port), after `markConnectFailed`:

```dart
  @override
  void markLaunchBlocked(SessionConnectJob job, String message) {
    _h.memberMaterializer.markMemberReady(job.sessionId, job.memberId);
    _h.failSessionConnect(job.sessionId, message);
  }
```

- [ ] **Step 7: Run the executor tests**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/launch/session_connect_executor_test.dart`
Expected: PASS.

- [ ] **Step 8: Analyze and commit**

```bash
cd client && flutter analyze
git add client/lib/services/chat/launch/connect/pre_connect_check.dart \
  client/lib/services/chat/session/session_create_request.dart \
  client/lib/services/chat/session/session_open_request.dart \
  client/lib/services/chat/launch/session/session_launch_coordinator.dart \
  client/lib/services/chat/launch/connect/session_connect_executor.dart \
  client/lib/services/chat/launch/session_launch_service.dart \
  client/test/services/chat/launch/session_connect_executor_test.dart
git commit -m "feat(launch): run landing readiness gate inside the connect job"
```

---

### Task 3: Stop waiting for an ACP runtime when the connect already failed

**Files:**
- Modify: `client/lib/pages/home_workspace/workspace/workspace_landing_prompt_delivery.dart:66-92`
- Test: `client/test/pages/home_workspace/workspace/workspace_landing_prompt_delivery_test.dart:224-245`

**Interfaces:**
- Consumes: `waitForLandingAcpRuntime({lookup, cancelled, cap, pollInterval})`
- Produces: `queueAcpLandingPromptDuringConnect` returns promptly with `connected: false` when `connect` settles `false`

- [ ] **Step 1: Write the failing test**

Append inside `main()` of `workspace_landing_prompt_delivery_test.dart`:

```dart
  test('aborts the runtime wait when connect fails', () async {
    final connect = Completer<bool>();

    final resultFuture = queueAcpLandingPromptDuringConnect(
      connect: connect.future,
      lookup: () => null,
      cancelled: () => false,
      message: 'hello from landing',
      // The production default is 10 minutes; the abort must not rely on it.
      pollInterval: const Duration(milliseconds: 1),
    );

    connect.complete(false);

    final result = await resultFuture.timeout(const Duration(seconds: 2));
    expect(result.connected, isFalse);
    expect(result.queued, isFalse);
  });
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/pages/home_workspace/workspace/workspace_landing_prompt_delivery_test.dart`
Expected: FAIL with a `TimeoutException` after 2 seconds (the loop keeps polling for the 10-minute cap).

- [ ] **Step 3: Implement the abort**

Replace the body of `queueAcpLandingPromptDuringConnect`:

```dart
  var connectSettled = false;
  var connectSucceeded = false;
  final connectedFuture = connect.then((ok) {
    connectSettled = true;
    connectSucceeded = ok;
    return ok;
  });

  final runtime = await waitForLandingAcpRuntime(
    lookup: lookup,
    cancelled: () =>
        cancelled() || (connectSettled && !connectSucceeded),
    cap: cap,
    pollInterval: pollInterval,
  );
  var queued = false;
  if (runtime != null && !cancelled()) {
    queued = runtime.sendPrompt(message);
  }
  final connected = await connectedFuture;
  if (connected && !queued && !cancelled()) {
    final lateRuntime = lookup();
    if (lateRuntime != null) {
      queued = lateRuntime.sendPrompt(message);
    }
  }
  return AcpLandingQueueResult(connected: connected, queued: queued);
```

- [ ] **Step 4: Run the delivery tests**

Run: `cd client && dart run tool/run_tests.dart test/pages/home_workspace/workspace/workspace_landing_prompt_delivery_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
cd client && flutter analyze
git add client/lib/pages/home_workspace/workspace/workspace_landing_prompt_delivery.dart \
  client/test/pages/home_workspace/workspace/workspace_landing_prompt_delivery_test.dart
git commit -m "fix(landing): abort ACP runtime wait when connect fails"
```

---

### Task 4: Submit without awaiting remote probes

**Files:**
- Modify: `client/lib/pages/home_workspace/workspace/unbound_compose_body.dart:86-87, 1081-1206`
- Modify: `client/lib/pages/home_workspace/workspace/workspace_chat_pane.dart:23-32, 240`
- Modify: `client/lib/pages/home_workspace/workspace/workspace_session_actions.dart:454-464, 523-537, 923-988`
- Modify: `client/lib/services/selection_ai/selection_ask_ai.dart:93-138, 159`
- Test: `client/test/pages/home_workspace/workspace/unbound_compose_instant_submit_test.dart` (create)

**Interfaces:**
- Consumes: `PreConnectCheck` (Task 2), `WorkspaceLandingLaunchGate.asyncBlock` / `asyncRemoteCliBlock` / `asyncRemoteCliBlockForSimple`, `landingLaunchBlockMessage(l10n, block, {registry})`
- Produces: `typedef LandingComposeSubmit = void Function(String message, LandingLaunchContext draft, [PreConnectCheck? preConnectCheck]);`
- Produces: `WorkspaceLandingMessageSubmitter(..., {PreConnectCheck? preConnectCheck, ...})`
- Produces: `submitWorkspaceLandingMessage(..., {PreConnectCheck? preConnectCheck})`

- [ ] **Step 1: Write the failing widget test**

Create `client/test/pages/home_workspace/workspace/unbound_compose_instant_submit_test.dart`:

```dart
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/cli_presets_cubit.dart';
import 'package:teampilot/cubits/launch_profile_cubit.dart';
import 'package:teampilot/cubits/plugin_cubit.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/cubits/skill_cubit.dart';
import 'package:teampilot/cubits/worktree_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/cli_binary_kind.dart';
import 'package:teampilot/models/cli_preset.dart';
import 'package:teampilot/models/runtime_target.dart';
import 'package:teampilot/models/ssh_profile.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/pages/home_workspace/workspace/unbound_compose_body.dart';
import 'package:teampilot/repositories/ssh_profile_repository.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_draft_cache.dart';
import 'package:teampilot/services/chat/launch/connect/pre_connect_check.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry_scope.dart';
import 'package:teampilot/services/commands/command_bus.dart';
import 'package:teampilot/services/remote/remote_cli_readiness.dart';
import 'package:teampilot/services/ssh/ssh_client_factory.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage/home_target_controller.dart';
import 'package:teampilot/services/storage/runtime_target_registry.dart';
import 'package:teampilot/services/storage/targets_repository.dart';
import 'package:teampilot/theme/app_theme.dart';

import '../../../support/compose_field_test_utils.dart';
import '../../../support/in_memory_filesystem.dart';
import '../../../support/post_frame_test_harness.dart';

class _MockChatCubit extends Mock implements ChatCubit {}

class _MockAppProviderCubit extends Mock implements AppProviderCubit {}

class _MockCliPresetsCubit extends Mock implements CliPresetsCubit {}

class _MockLaunchProfileCubit extends Mock implements LaunchProfileCubit {}

class _MockPluginCubit extends Mock implements PluginCubit {}

class _MockSessionPreferencesCubit extends Mock
    implements SessionPreferencesCubit {}

class _MockSkillCubit extends Mock implements SkillCubit {}

class _MockWorktreeCubit extends Mock implements WorktreeCubit {}

void _stubCubit<TState>(Cubit<TState> cubit, TState state) {
  when(() => cubit.state).thenReturn(state);
  when(() => cubit.stream).thenAnswer((_) => Stream<TState>.empty());
}

/// Never answers; the landing submit must not wait for it.
class _HangingReadiness extends RemoteCliReadinessService {
  _HangingReadiness()
    : super(
        registry: CliToolRegistry.builtIn(),
        sshClientFactory: _ThrowingSshClientFactory(),
        profileById: (_) => null,
        cliPathOverride: (_, __) async => null,
        setCliPathOverride: (_, __, ___) async {},
      );

  @override
  Future<RemoteCliReadiness> probe({
    required RuntimeTarget target,
    required CliTool cli,
    CliBinaryKind kind = CliBinaryKind.cli,
  }) {
    return Completer<RemoteCliReadiness>().future;
  }
}

class _ThrowingSshClientFactory implements SshClientFactory {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Future<HomeTargetController> _controllerWithSshProfile() async {
  const root = '/tp-test-instant-submit';
  final fs = InMemoryFilesystem();
  final sshRepo = SshProfileRepository(
    rootDir: root,
    fs: fs,
    storage: fakeHomeStorage(filesystem: fs),
  );
  await sshRepo.save(
    const SshProfile(
      id: 'host-a',
      name: 'Build host',
      host: 'host',
      username: 'u',
    ),
  );
  return HomeTargetController(
    registry: RuntimeTargetRegistry(
      repo: TargetsRepository(rootDir: root, fs: fs),
      sshProfileRepo: sshRepo,
      isWindows: false,
      isAndroid: false,
    ),
    current: RuntimeTarget.local,
    switchTo: (_) async {},
  );
}

void main() {
  setUp(() {
    setUpTestAppStorage();
    composeDraftCache.clear();
  });
  tearDown(tearDownTestAppStorage);

  testWidgets('send does not wait for a hanging remote readiness probe', (
    tester,
  ) async {
    final workspace = Workspace(
      workspaceId: 'workspace-1',
      folders: const [
        WorkspaceFolder(path: '/remote', targetId: 'ssh:host-a'),
      ],
      createdAt: 1,
    );
    final controller = await _controllerWithSshProfile();
    final chatCubit = _MockChatCubit();
    final appProviderCubit = _MockAppProviderCubit();
    final cliPresetsCubit = _MockCliPresetsCubit();
    final launchProfileCubit = _MockLaunchProfileCubit();
    final pluginCubit = _MockPluginCubit();
    final sessionPreferencesCubit = _MockSessionPreferencesCubit();
    final skillCubit = _MockSkillCubit();
    final worktreeCubit = _MockWorktreeCubit();

    _stubCubit(chatCubit, ChatState(workspaces: [workspace]));
    _stubCubit(appProviderCubit, const AppProviderState());
    _stubCubit(
      cliPresetsCubit,
      CliPresetsState(
        presets: [
          CliPreset(
            id: 'preset-1',
            name: 'Claude',
            cli: CliTool.claude,
            provider: '',
            model: '',
            createdAt: 1,
            updatedAt: 1,
          ),
        ],
      ),
    );
    _stubCubit(launchProfileCubit, const LaunchProfileState());
    _stubCubit(pluginCubit, const PluginState());
    _stubCubit(sessionPreferencesCubit, SessionPreferencesState());
    _stubCubit(skillCubit, const SkillState());
    _stubCubit(worktreeCubit, const WorktreeState());
    when(() => worktreeCubit.worktreesForProject(any())).thenReturn(const []);
    when(
      () => worktreeCubit.selectProject(
        any(),
        preferWorktreePath: any(named: 'preferWorktreePath'),
      ),
    ).thenAnswer((_) async {});
    when(() => chatCubit.remoteCliReadiness).thenReturn(_HangingReadiness());

    var submits = 0;
    PreConnectCheck? capturedCheck;
    final theme = buildDarkTheme();
    await tester.pumpWidget(
      MultiRepositoryProvider(
        providers: [
          RepositoryProvider<CommandBus>(create: (_) => CommandBus()),
          RepositoryProvider<HomeStorage>.value(value: testHomeStorage),
          RepositoryProvider<HomeTargetController>.value(value: controller),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ChatCubit>.value(value: chatCubit),
            BlocProvider<AppProviderCubit>.value(value: appProviderCubit),
            BlocProvider<CliPresetsCubit>.value(value: cliPresetsCubit),
            BlocProvider<LaunchProfileCubit>.value(value: launchProfileCubit),
            BlocProvider<PluginCubit>.value(value: pluginCubit),
            BlocProvider<SessionPreferencesCubit>.value(
              value: sessionPreferencesCubit,
            ),
            BlocProvider<SkillCubit>.value(value: skillCubit),
            BlocProvider<WorktreeCubit>.value(value: worktreeCubit),
          ],
          child: CliToolRegistryScope(
            registry: CliToolRegistry.builtIn(),
            child: MaterialApp(
              theme: theme,
              localizationsDelegates: appLocalizationsDelegates,
              supportedLocales: appLocalizationsSupportedLocales,
              home: TpTheme(
                data: TpThemeData.fromColorScheme(theme.colorScheme, scale: 1),
                child: Scaffold(
                  body: UnboundComposeBody(
                    workspace: workspace,
                    onSubmit: (message, draft, [check]) {
                      submits++;
                      capturedCheck = check;
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await enterComposeText(tester, 'ship it');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(submits, 1, reason: 'submit must not await the readiness probe');
    expect(capturedCheck, isNotNull);
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/pages/home_workspace/workspace/unbound_compose_instant_submit_test.dart`
Expected: FAIL — either a compile error for `PreConnectCheck? capturedCheck` (typedef exists after Task 2) or `submits == 0` because the submit path awaits the hanging probe.

- [ ] **Step 3: Extend the submit typedef and pane forwarding**

In `unbound_compose_body.dart`:

```dart
typedef LandingComposeSubmit =
    void Function(
      String message,
      LandingLaunchContext draft, [
      PreConnectCheck? preConnectCheck,
    ]);
```

Add the import `../../../services/chat/launch/connect/pre_connect_check.dart`.

In `workspace_chat_pane.dart`, extend the submitter typedef:

```dart
typedef WorkspaceLandingMessageSubmitter =
    Future<bool> Function(
      BuildContext context,
      Workspace workspace, {
      required LandingLaunchContext launch,
      required String message,
      String? workingDirectory,
      String? expertKey,
      PreConnectCheck? preConnectCheck,
      void Function(String sessionId)? onSessionOpened,
    });
```

Import `pre_connect_check.dart` in the pane, and update the landing wiring:

```dart
            onSubmit: (message, draft, [preConnectCheck]) => unawaited(
              _submit(message, draft, preConnectCheck),
            ),
```

Change `_submit`'s signature to:

```dart
  Future<void> _submit(
    String message,
    LandingLaunchContext draft, [
    PreConnectCheck? preConnectCheck,
  ]) async {
```

and pass `preConnectCheck: preConnectCheck` in the `widget.submitter(...)` call.

In `workspace_session_actions.dart`, add the named parameter to `submitWorkspaceLandingMessage`:

```dart
  PreConnectCheck? preConnectCheck,
```

import `../../../services/chat/launch/connect/pre_connect_check.dart`, forward it to `_requestCreateWorkspaceConversation(..., preConnectCheck: preConnectCheck)`; that function gets the same named parameter and forwards it to `buildWorkspaceConversationCreateRequest(..., preConnectCheck: preConnectCheck)`; that builder gets the same parameter and sets `preConnectCheck: preConnectCheck` on `SessionCreateRequest`.

In `selection_ask_ai.dart`, change `_submit` to take an optional positional check, change the wiring to `onSubmit: (message, draft, [check]) => unawaited(_submit(message, draft, check))`, and forward `preConnectCheck: preConnectCheck` to `submitWorkspaceLandingMessage`:

```dart
  Future<void> _submit(
    String message,
    LandingLaunchContext draft, [
    PreConnectCheck? preConnectCheck,
  ]) async {
```

- [ ] **Step 4: Replace the awaited gate with a post-navigation closure**

Add to `_UnboundComposeBodyState`:

```dart
  PreConnectCheck _buildPreConnectCheck({
    required List<CliPreset> presets,
    required LandingLaunchContext draft,
    required Workspace workspace,
    required TeamProfile? team,
  }) {
    final l10n = context.l10n;
    final registry =
        CliToolRegistryScope.maybeOf(context) ?? CliToolRegistry.builtIn();
    final readiness = context.read<ChatCubit>().remoteCliReadiness;
    final targets = _runtimeTargets;
    final home = _homeTargetForLaunch();
    final projectPath = draft.isPersonal
        ? _projectResolver().resolveSelectedProjectPath()
        : '';
    final gate = _launchGate;
    final teamMode = _conversationMode == _LandingConversationMode.team;
    return () async {
      WorkspaceLandingLaunchBlock? block;
      if (teamMode && team != null) {
        block = await gate.asyncBlock(team: team, globalPresets: presets);
        if (block == null && readiness != null) {
          block = await gate.asyncRemoteCliBlock(
            workspace: workspace,
            team: team,
            globalPresets: presets,
            selectableTargets: targets,
            readiness: readiness,
          );
        }
      } else if (readiness != null) {
        block = await gate.asyncRemoteCliBlockForSimple(
          workspace: workspace,
          draft: draft,
          projectFolderPath: projectPath,
          globalPresets: presets,
          selectableTargets: targets,
          readiness: readiness,
          home: home,
        );
      }
      if (block == null) return null;
      return landingLaunchBlockMessage(l10n, block, registry: registry);
    };
  }
```

Rewrite the tail of `_runLaunchGateSubmit` — keep the generation branch, `localBlock`, and the team `syncBlock` / cached-warning checks unchanged, then delete the awaited `asyncBlock` / `asyncRemoteCliBlock` / `asyncRemoteCliBlockForSimple` sections and finish with:

```dart
    widget.onSubmit(
      text,
      draft,
      _buildPreConnectCheck(
        presets: presets,
        draft: draft,
        workspace: workspace,
        team: team,
      ),
    );
    _clip.clear();
    if (mounted) {
      setState(() {
        _launchWarningBlock = null;
      });
    }
```

- [ ] **Step 5: Run the widget test and the pane/actions suites**

Run:
```bash
cd client && dart run tool/run_tests.dart \
  test/pages/home_workspace/workspace/unbound_compose_instant_submit_test.dart \
  test/pages/home_workspace/workspace/workspace_chat_pane_submit_test.dart \
  test/pages/home_workspace/workspace/unbound_compose_remote_acp_readiness_test.dart
```
Expected: PASS (the last file asserts the background readiness panel still renders).

- [ ] **Step 6: Analyze and commit**

```bash
cd client && flutter analyze
git add client/lib/pages/home_workspace/workspace/unbound_compose_body.dart \
  client/lib/pages/home_workspace/workspace/workspace_chat_pane.dart \
  client/lib/pages/home_workspace/workspace/workspace_session_actions.dart \
  client/lib/services/selection_ai/selection_ask_ai.dart \
  client/test/pages/home_workspace/workspace/unbound_compose_instant_submit_test.dart
git commit -m "feat(landing): submit before remote readiness probes finish"
```

---

### Task 5: Stage the session, paint the bubble, then resolve the rest

**Files:**
- Modify: `client/lib/pages/home_workspace/workspace/workspace_session_actions.dart:465-609`
- Modify: `client/lib/pages/home_workspace/workspace/workspace_chat_pane.dart:107-191` (bubble publication moves into the pane's `onSessionOpened`)
- Test: `client/test/pages/home_workspace/workspace/workspace_chat_pane_submit_test.dart`

**Interfaces:**
- Consumes: `ChatCubit.beginPendingLandingPrompt`, `ChatCubit.state.sessions`, `ExpertMemberResolver.resolve` (sync), `ExpertMemberResolver.resolveMember` (async, deferred)
- Produces: landing submit publishes the pending bubble before the delivery future settles; no `SessionRepository.loadSession` on the staging path

- [ ] **Step 1: Write the failing pane test**

In `workspace_chat_pane_submit_test.dart`, add a `ChatCubit? chatCubit` override to `_pane` — when provided, use it instead of the internal mock and stub it with the same `ChatState(workspaces: [workspace])` + `activePod == null` stubs the internal one gets. Add this test:

```dart
  testWidgets(
    'session open publishes the pending bubble before delivery settles',
    (tester) async {
      final delivery = Completer<bool>();
      final chatCubit = _MockChatCubit();
      await tester.pumpWidget(
        _pane(
          chatCubit: chatCubit,
          submitter:
              (
                _,
                _, {
                required launch,
                required message,
                workingDirectory,
                expertKey,
                preConnectCheck,
                onSessionOpened,
              }) async {
                onSessionOpened?.call('session-1');
                return delivery.future;
              },
          drafts: _LandingDrafts(),
        ),
      );
      await _settleLanding(tester);

      await _submitLanding(tester, 'hello from landing');

      verify(
        () => chatCubit.beginPendingLandingPrompt(
          sessionId: 'session-1',
          text: 'hello from landing',
        ),
      ).called(1);
      expect(delivery.isCompleted, isFalse);
    },
  );
```

`_submitLanding(tester, message)` invokes `onSubmit(message, LandingLaunchContext(...))`; the optional positional third argument means existing calls stay valid.

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/pages/home_workspace/workspace/workspace_chat_pane_submit_test.dart`
Expected: FAIL — `beginPendingLandingPrompt` is never called from the pane.

- [ ] **Step 3: Publish the bubble in the pane's `onSessionOpened`**

In `WorkspaceChatPane._submit`, capture the cubit at the top:

```dart
    final chatCubit = context.read<ChatCubit>();
```

and change the staging callback:

```dart
        onSessionOpened: (sessionId) {
          chatCubit.beginPendingLandingPrompt(
            sessionId: sessionId,
            text: message,
          );
          unawaited(
            widget.landingDraftCleaner(workspace.workspaceId, storage: storage),
          );
        },
```

- [ ] **Step 4: Remove every unbounded await from the staging path in `submitWorkspaceLandingMessage`**

Replace the expert block at `workspace_session_actions.dart:479-502` so the async lookup is deferred:

```dart
  // Simple always carries a resolved expert key (selected or builtin default).
  final trimmedExpert = isPersonal
      ? resolveLandingSessionExpertKey(expertKey ?? launch.expertKey)
      : (expertKey?.trim() ?? launch.expertKey?.trim() ?? '');
  final homeStorage = context.read<HomeStorage>();
  final expertHubState = context
      .read<ExpertHubCubit>()
      .state;
  final expertNeedsLookup = isPersonal &&
      ExpertMemberResolver.resolve(
            key: trimmedExpert,
            hubState: expertHubState,
          ) ==
          null;
```

Then, right before `_requestCreateWorkspaceConversation(...)`, wrap the incoming check:

```dart
  final PreConnectCheck? gatedPreConnect = expertNeedsLookup
      ? () async {
          final resolved = await ExpertMemberResolver.resolveMember(
            key: trimmedExpert,
            localStore: LocalExpertStore(
              fs: homeStorage.fs,
              dirOverride: homeStorage.paths.memberHubLocalTemplatesDir,
            ),
            hubState: expertHubState,
          );
          if (resolved == null) return l10n.expert.hubNotFound;
          return await preConnectCheck?.call();
        }
      : preConnectCheck;
```

Pass `preConnectCheck: gatedPreConnect` into `_requestCreateWorkspaceConversation`.

Replace the post-status block (currently `openSession` → `onSessionOpened` → `_sessionById` → title → member → bubble) with:

```dart
  // Publish the bubble before the tab swap so the first chat frame already
  // shows the user turn.
  chatCubit.beginPendingLandingPrompt(
    sessionId: plannedSessionId,
    text: trimmed,
  );

  // Landing unmounts ChatPage while a Run tab (启动配置) may still be active;
  // ensureTab does not steal focus from run/shell/file — select explicitly.
  if (context.mounted) {
    context.read<WorkbenchCubit>().openSession(
      liveWorkspace.workspaceId,
      plannedSessionId,
    );
  }

  if (trimmedExpert.isNotEmpty && context.mounted) {
    unawaited(
      ExpertHubRecentStore(
        storage: homeStorage,
      ).touch(trimmedExpert),
    );
  }

  onSessionOpened?.call(plannedSessionId);

  // The provisional snapshot was appended when the coordinator staged the
  // session; a synchronous state lookup avoids a remote `loadSession` before
  // the bubble paints.
  final session = chatCubit.state.sessions
      .where((s) => s.sessionId == plannedSessionId)
      .firstOrNull;
  if (session == null) {
    appLogger.w(
      'submitWorkspaceLandingMessage: session missing after open '
      'sessionId=$plannedSessionId workspace=${liveWorkspace.workspaceId}',
    );
    return false;
  }

  // Landing inject bypasses FirstUserLineCapture (keyboard path only); rename
  // before connect so the tab title appears while the session is still launching.
  unawaited(
    applyLandingPromptTitleBestEffort(
      chatCubit: chatCubit,
      sessionId: session.sessionId,
      prompt: trimmed,
    ),
  );
```

Keep the existing `memberId`, `beginPendingLandingPrompt` after member resolution (idempotent), pending record, and delivery block. Delete the now-unused `repo` local and the `_sessionById` helper (lines ~812-825) if nothing else uses it; run `flutter analyze` and remove the import only if the analyzer flags it.

- [ ] **Step 5: Run the pane tests**

Run: `cd client && dart run tool/run_tests.dart test/pages/home_workspace/workspace/workspace_chat_pane_submit_test.dart`
Expected: PASS.

- [ ] **Step 6: Analyze and commit**

```bash
cd client && flutter analyze
git add client/lib/pages/home_workspace/workspace/workspace_session_actions.dart \
  client/lib/pages/home_workspace/workspace/workspace_chat_pane.dart \
  client/test/pages/home_workspace/workspace/workspace_chat_pane_submit_test.dart
git commit -m "feat(landing): stage the session and bubble before the async launch tail"
```

---

### Task 6: Order landing draft writes and restore the draft on failure

**Files:**
- Modify: `client/lib/pages/home_workspace/workspace/workspace_chat_pane.dart:94-191`
- Test: `client/test/pages/home_workspace/workspace/workspace_chat_pane_submit_test.dart:60-83, 182-238`

**Interfaces:**
- Consumes: `ComposeDraftCache.saveLanding` / `clearLandingPersistent`, `ComposeDraft`
- Produces: `_WorkspaceChatPaneState._chainDraftWrite(Future<void> Function() write)`; draft restore on `delivered == false`

- [ ] **Step 1: Point the test draft helper at the real home storage**

Replace `_LandingDrafts` (lines 60-83) so the pane's shared-cache restore writes
to the same store the assertions read:

```dart
class _LandingDrafts {
  _LandingDrafts._(this.store);

  factory _LandingDrafts() => _LandingDrafts._(
    ComposeDraftStore(
      fs: testHomeStorage.fs,
      rootPath: testHomeStorage.appDataRoot,
    ),
  );

  final ComposeDraftStore store;

  ComposeDraftCache get cache => composeDraftCache;

  Future<void> seed(String workspaceId, String text) async {
    composeDraftCache.setLandingDraft(
      workspaceId,
      ComposeDraft(text: text),
    );
    await store.saveLanding(workspaceId, ComposeDraft(text: text));
  }

  Future<void> clear(String workspaceId) async {
    await composeDraftCache.clearLandingPersistent(
      workspaceId,
      storage: testHomeStorage,
    );
    composeDraftCache.clearLandingDraft(workspaceId);
  }
}
```

- [ ] **Step 2: Write the failing restore test**

Add after `failed delivery retains landing drafts`:

```dart
  testWidgets(
    'failed delivery restores the landing draft after the tab was staged',
    (tester) async {
      const workspaceId = 'workspace-1';
      const draft = 'retry after a failed connect';
      final drafts = _LandingDrafts();
      await drafts.seed(workspaceId, draft);

      await tester.pumpWidget(
        _pane(
          submitter:
              (
                _,
                _, {
                required launch,
                required message,
                workingDirectory,
                expertKey,
                preConnectCheck,
                onSessionOpened,
              }) async {
                onSessionOpened?.call('session-1');
                return false;
              },
          drafts: drafts,
        ),
      );
      await _settleLanding(tester);

      await _submitLanding(tester, draft);
      await _waitForDraft(tester, drafts, workspaceId, draft);

      expect(drafts.cache.landingDraft(workspaceId)?.text, draft);
      expect((await drafts.store.loadLanding(workspaceId))?.text, draft);
    },
  );
```

Add the helper at the bottom:

```dart
Future<void> _waitForDraft(
  WidgetTester tester,
  _LandingDrafts drafts,
  String workspaceId,
  String text,
) async {
  await tester.runAsync(() async {
    for (var i = 0; i < 100; i++) {
      final stored = await drafts.store.loadLanding(workspaceId);
      if (stored?.text == text) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });
}
```

- [ ] **Step 3: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/pages/home_workspace/workspace/workspace_chat_pane_submit_test.dart`
Expected: FAIL — the draft was cleared at staging and never restored.

- [ ] **Step 4: Add the write chain and the restore**

In `_WorkspaceChatPaneState`:

```dart
  Future<void> _draftWrites = Future<void>.value();

  void _chainDraftWrite(Future<void> Function() write) {
    _draftWrites = _draftWrites
        .catchError((Object _) {})
        .then((_) => write())
        .catchError((Object error, StackTrace stackTrace) {
          appLogger.w(
            'landing draft write failed',
            error: error,
            stackTrace: stackTrace,
          );
        });
  }
```

Add imports: `../../../services/chat/conversation/compose/compose_draft.dart` and `../../../utils/logging/logger.dart`.

Rewrite the draft/persist/cleaner calls in `_submit`:

```dart
      if (!context.mounted) return;
      _chainDraftWrite(
        () => widget.landingDraftPersister(
          workspace.workspaceId,
          draft,
          storage: storage,
        ),
      );
```

(remove the `await` and the following `mounted` guard that only served it).

Generation branch cleanup:

```dart
        if (delivered) {
          _chainDraftWrite(
            () => widget.landingDraftCleaner(
              workspace.workspaceId,
              storage: storage,
            ),
          );
        }
```

Main branch:

```dart
      if (delivered) {
        _chainDraftWrite(
          () => widget.landingDraftCleaner(
            workspace.workspaceId,
            storage: storage,
          ),
        );
      } else {
        _chainDraftWrite(() async {
          await composeDraftCache.saveLanding(
            workspace.workspaceId,
            ComposeDraft(text: message),
            storage: storage,
          );
          await widget.landingDraftPersister(
            workspace.workspaceId,
            draft,
            storage: storage,
          );
        });
      }
```

and the `onSessionOpened` cleaner from Task 5 becomes:

```dart
          _chainDraftWrite(
            () => widget.landingDraftCleaner(
              workspace.workspaceId,
              storage: storage,
            ),
          );
```

Because everything runs on `_draftWrites`, the order is always: persist → clear-at-staging → (restore on failure | final clear on success).

- [ ] **Step 5: Run the pane tests**

Run: `cd client && dart run tool/run_tests.dart test/pages/home_workspace/workspace/workspace_chat_pane_submit_test.dart`
Expected: PASS, including the pre-existing "session open clears landing drafts without waiting for delivery".

- [ ] **Step 6: Analyze and commit**

```bash
cd client && flutter analyze
git add client/lib/pages/home_workspace/workspace/workspace_chat_pane.dart \
  client/test/pages/home_workspace/workspace/workspace_chat_pane_submit_test.dart
git commit -m "fix(landing): order draft writes and restore text after a failed delivery"
```

---

### Task 7: Write-behind compose draft persistence

**Files:**
- Create: `client/lib/services/chat/conversation/compose/compose_draft_write_queue.dart`
- Modify: `client/lib/services/chat/conversation/compose/compose_draft_cache.dart:16-71, 124-127`
- Modify: `client/lib/pages/home_workspace/workspace/unbound_compose_body.dart:288-300, 478-487`
- Test: `client/test/services/chat/conversation/compose/compose_draft_write_queue_test.dart` (create)
- Test: `client/test/services/chat/conversation/compose/compose_draft_cache_test.dart`

**Interfaces:**
- Produces: `ComposeDraftWriteQueue({Duration delay = const Duration(milliseconds: 500)})`, `enqueue(String key, Future<void> Function() write)`, `Future<void> flush(String key)`, `Future<void> writeNow(String key, Future<void> Function() write)`, `void reset()`
- Produces: `ComposeDraftCache.queueLanding(String workspaceId, ComposeDraft draft, {required HomeStorage storage})`, `Future<void> flushLanding(String workspaceId)`
- `clearLandingPersistent` becomes ordered (cancels a pending debounce, then clears after any in-flight write)

- [ ] **Step 1: Write the failing queue tests**

Create `client/test/services/chat/conversation/compose/compose_draft_write_queue_test.dart`:

```dart
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_draft_write_queue.dart';

void main() {
  test('coalesces rapid enqueues into one write after the debounce', () {
    fakeAsync((async) {
      final writes = <String>[];
      final queue = ComposeDraftWriteQueue();

      queue.enqueue('ws', () async => writes.add('a'));
      async.elapse(const Duration(milliseconds: 300));
      queue.enqueue('ws', () async => writes.add('b'));
      async.elapse(const Duration(milliseconds: 499));
      expect(writes, isEmpty);

      async.elapse(const Duration(milliseconds: 1));
      expect(writes, <String>['b']);
      queue.reset();
    });
  });

  test('flush writes the pending snapshot immediately', () async {
    final writes = <String>[];
    final queue = ComposeDraftWriteQueue();

    queue.enqueue('ws', () async => writes.add('draft'));
    await queue.flush('ws');

    expect(writes, <String>['draft']);
    queue.reset();
  });

  test('writeNow waits for an in-flight write before clearing', () async {
    final order = <String>[];
    final gate = Completer<void>();
    final queue = ComposeDraftWriteQueue();

    queue.enqueue('ws', () async {
      order.add('draft');
      await gate.future;
    });
    final flushing = queue.flush('ws');
    final clearing = queue.writeNow('ws', () async => order.add('clear'));

    gate.complete();
    await Future.wait([flushing, clearing]);

    expect(order, <String>['draft', 'clear']);
    queue.reset();
  });

  test('a failed write does not poison the chain', () async {
    final writes = <String>[];
    final queue = ComposeDraftWriteQueue();

    queue.enqueue('ws', () async => throw StateError('sfp down'));
    await queue.flush('ws');

    await queue.writeNow('ws', () async => writes.add('recovered'));
    expect(writes, <String>['recovered']);
    queue.reset();
  });

  test('keys are independent', () {
    fakeAsync((async) {
      final writes = <String>[];
      final queue = ComposeDraftWriteQueue();

      queue.enqueue('a', () async => writes.add('a'));
      queue.enqueue('b', () async => writes.add('b'));
      async.elapse(const Duration(milliseconds: 500));

      expect(writes, <String>['a', 'b']);
      queue.reset();
    });
  });
}
```

- [ ] **Step 2: Run the queue tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/conversation/compose/compose_draft_write_queue_test.dart`
Expected: compile failure (file does not exist).

- [ ] **Step 3: Implement the queue**

Create `compose_draft_write_queue.dart`:

```dart
import 'dart:async';

/// Debounced, coalescing, per-key ordered writer for compose drafts.
///
/// One timer per key collapses a burst of keystrokes into a single write.
/// All persistence for a key is serialized on one chain, so an immediate
/// clear can never land before the draft write it is meant to replace.
class ComposeDraftWriteQueue {
  ComposeDraftWriteQueue({
    this.delay = const Duration(milliseconds: 500),
  });

  final Duration delay;

  final Map<String, Timer> _timers = {};
  final Map<String, Future<void> Function()> _pending = {};
  final Map<String, Future<void>> _chains = {};

  /// Replaces the pending snapshot for [key] and schedules a debounced write.
  void enqueue(String key, Future<void> Function() write) {
    _timers.remove(key)?.cancel();
    _pending[key] = write;
    _timers[key] = Timer(delay, () {
      _drain(key);
    });
  }

  /// Writes the pending snapshot now; no-op when nothing is pending.
  Future<void> flush(String key) => _drain(key);

  /// Cancels the pending snapshot and writes [write] after any in-flight write.
  Future<void> writeNow(String key, Future<void> Function() write) {
    _timers.remove(key)?.cancel();
    _pending.remove(key);
    return _append(key, write);
  }

  /// Cancels timers and forgets pending snapshots (test/app teardown).
  void reset() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _pending.clear();
    _chains.clear();
  }

  Future<void> _drain(String key) {
    _timers.remove(key)?.cancel();
    final write = _pending.remove(key);
    if (write == null) return _chains[key] ?? Future<void>.value();
    return _append(key, write);
  }

  Future<void> _append(String key, Future<void> Function() write) {
    // `guarded` never completes with an error: draft persistence is
    // best-effort and a dropped write must not break later writes.
    final guarded = (_chains[key] ?? Future<void>.value())
        .catchError((Object _) {})
        .then((_) => write())
        .catchError((Object _) {});
    _chains[key] = guarded;
    return guarded;
  }
}
```

- [ ] **Step 4: Run the queue tests**

Run: `cd client && dart run tool/run_tests.dart test/services/chat/conversation/compose/compose_draft_write_queue_test.dart`
Expected: PASS.

- [ ] **Step 5: Wire the queue into `ComposeDraftCache`**

In `compose_draft_cache.dart`, add the import and constructor parameter:

```dart
import 'compose_draft_write_queue.dart';
```

```dart
  ComposeDraftCache({
    Map<String, ComposeDraft>? store,
    ComposeDraftStore? persistentStore,
    ComposeDraftWriteQueue? landingWrites,
  }) : _store = store ?? {},
       _persistentStoreOverride = persistentStore,
       _landingWrites = landingWrites ?? ComposeDraftWriteQueue();

  final Map<String, ComposeDraft> _store;
  final ComposeDraftStore? _persistentStoreOverride;
  final ComposeDraftWriteQueue _landingWrites;
```

Add queue methods and make `saveLanding` / `clearLandingPersistent` ordered:

```dart
  /// Records [draft] in memory and schedules a debounced disk write.
  void queueLanding(
    String workspaceId,
    ComposeDraft draft, {
    required HomeStorage storage,
  }) {
    setLandingDraft(workspaceId, draft);
    final key = _landingPrefix + workspaceId;
    _landingWrites.enqueue(
      key,
      () => _persistentStore(storage).saveLanding(workspaceId, draft),
    );
  }

  /// Writes any debounced draft for [workspaceId] now.
  Future<void> flushLanding(String workspaceId) =>
      _landingWrites.flush(_landingPrefix + workspaceId);

  Future<void> saveLanding(
    String workspaceId,
    ComposeDraft draft, {
    required HomeStorage storage,
  }) async {
    setLandingDraft(workspaceId, draft);
    await _landingWrites.writeNow(
      _landingPrefix + workspaceId,
      () => _persistentStore(storage).saveLanding(workspaceId, draft),
    );
  }

  Future<void> clearLandingPersistent(
    String workspaceId, {
    required HomeStorage storage,
  }) => _landingWrites.writeNow(
    _landingPrefix + workspaceId,
    () => _persistentStore(storage).saveLanding(
      workspaceId,
      const ComposeDraft(text: ''),
    ),
  );
```

Update `clear()`:

```dart
  @visibleForTesting
  void clear() {
    _store.clear();
    _landingWrites.reset();
  }
```

- [ ] **Step 6: Add a cache-level test**

In `compose_draft_cache_test.dart` add the imports:

```dart
import 'package:teampilot/services/chat/conversation/compose/compose_draft_write_queue.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
```

and the test (the file already imports `InMemoryFilesystem`, `ComposeDraft`, `ComposeDraftStore`):

```dart
  test('queueLanding debounces, flushLanding writes the last snapshot',
      () async {
    final fs = InMemoryFilesystem();
    final storage = HomeStorage.forTesting(
      filesystem: fs,
      paths: AppPaths('/queue-home'),
    );
    final store = ComposeDraftStore(fs: fs, rootPath: '/queue-home');
    final cache = ComposeDraftCache(
      persistentStore: store,
      landingWrites: ComposeDraftWriteQueue(delay: Duration.zero),
    );

    cache.queueLanding('ws-1', const ComposeDraft(text: 'a'), storage: storage);
    cache.queueLanding('ws-1', const ComposeDraft(text: 'ab'), storage: storage);
    await cache.flushLanding('ws-1');

    expect((await store.loadLanding('ws-1'))?.text, 'ab');
    expect(cache.landingDraft('ws-1')?.text, 'ab');
    cache.clear();
  });
```

- [ ] **Step 7: Use the queue from the compose body and flush on dispose**

`unbound_compose_body.dart` — `_syncComposeDraft`:

```dart
  void _syncComposeDraft() {
    if (_suppressDraftSync) return;
    composeDraftCache.queueLanding(
      widget.workspace.workspaceId,
      ComposeDraft(
        text: _controller.text,
        tokens: _controller.document.tokens,
      ),
      storage: _homeStorage,
    );
  }
```

and in `dispose`, before `super.dispose()`:

```dart
    unawaited(composeDraftCache.flushLanding(widget.workspace.workspaceId));
```

- [ ] **Step 8: Run the compose tests**

Run:
```bash
cd client && dart run tool/run_tests.dart \
  test/services/chat/conversation/compose/compose_draft_write_queue_test.dart \
  test/services/chat/conversation/compose/compose_draft_cache_test.dart \
  test/pages/home_workspace/workspace/unbound_compose_instant_submit_test.dart
```
Expected: PASS.

- [ ] **Step 9: Analyze and commit**

```bash
cd client && flutter analyze
git add client/lib/services/chat/conversation/compose/compose_draft_write_queue.dart \
  client/lib/services/chat/conversation/compose/compose_draft_cache.dart \
  client/lib/pages/home_workspace/workspace/unbound_compose_body.dart \
  client/test/services/chat/conversation/compose/compose_draft_write_queue_test.dart \
  client/test/services/chat/conversation/compose/compose_draft_cache_test.dart
git commit -m "perf(compose): debounce landing draft persistence behind an ordered queue"
```

---

### Task 8: Probe only the requested ACP adapter on remote hosts

**Files:**
- Modify: `client/lib/services/cli/acp_adapter_discovery.dart:50-74`
- Modify: `client/lib/services/remote/remote_cli_readiness.dart:452-464`
- Test: `client/test/services/cli/acp_adapter_discovery_test.dart:50-67`

**Interfaces:**
- Produces: `Future<String?> AcpAdapterDiscovery.locateRemoteCli(CliTool cli, {required SshCommandRunner run})`
- Consumes: `DefaultRemoteCliLocator`, `AcpSettingsCapability`

- [ ] **Step 1: Write the failing test**

Append in `acp_adapter_discovery_test.dart`:

```dart
  test('locateRemoteCli probes only the requested CLI', () async {
    final discovery = AcpAdapterDiscovery(registry: CliToolRegistry.builtIn());
    final commands = <String>[];

    final path = await discovery.locateRemoteCli(
      CliTool.claude,
      run: (command) async {
        commands.add(command);
        return const SshCommandResult(
          exitCode: 0,
          stdout: '/home/u/.local/bin/claude-agent-acp\n',
        );
      },
    );

    expect(path, '/home/u/.local/bin/claude-agent-acp');
    expect(commands, hasLength(1));
    expect(commands.single, contains('claude-agent-acp'));
  });

  test('locateRemoteCli returns null for a CLI without a separate adapter',
      () async {
    final discovery = AcpAdapterDiscovery(registry: CliToolRegistry.builtIn());
    var calls = 0;

    final path = await discovery.locateRemoteCli(
      CliTool.cursor,
      run: (_) async {
        calls++;
        return const SshCommandResult(exitCode: 0, stdout: '/opt/x\n');
      },
    );

    expect(path, isNull);
    expect(calls, 0);
  });
```

`CliTool.cursor` has no separate adapter — the existing `locateRemote` test in this file already asserts cursor is absent from the located map.

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/cli/acp_adapter_discovery_test.dart`
Expected: compile failure (`locateRemoteCli` is not defined).

- [ ] **Step 3: Implement the single-CLI locate**

In `acp_adapter_discovery.dart`, add:

```dart
  /// Locates the separate ACP adapter for one [cli] over [run].
  ///
  /// Returns null when the CLI has no separate adapter or the probe cannot
  /// resolve an absolute path.
  Future<String?> locateRemoteCli(
    CliTool cli, {
    required SshCommandRunner run,
  }) async {
    final settings = _registry.capability<AcpSettingsCapability>(cli);
    final name = settings?.adapterExecutableName?.trim() ?? '';
    if (settings == null || !settings.usesSeparateAdapter || name.isEmpty) {
      return null;
    }
    try {
      final path =
          (await DefaultRemoteCliLocator(name).locate(run))?.trim() ?? '';
      return path.isEmpty ? null : path;
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[acp-adapter] remote locate failed cli=${cli.value} name=$name',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }
```

and rewrite `locateRemote` to delegate:

```dart
  Future<Map<CliTool, String>> locateRemote({
    required SshCommandRunner run,
  }) async {
    final located = <CliTool, String>{};
    for (final def in _registry.launchable) {
      final path = await locateRemoteCli(def.id, run: run);
      if (path != null) located[def.id] = path;
    }
    return located;
  }
```

In `remote_cli_readiness.dart`, replace the body of `_locateAdapterWithRun`:

```dart
    final stored = (await acpAdapterPathOverride(target.id, cli.value) ?? '')
        .trim();
    if (stored.isNotEmpty) return stored;
    return AcpAdapterDiscovery(
      registry: registry,
    ).locateRemoteCli(cli, run: run);
```

- [ ] **Step 4: Run the discovery and readiness tests**

Run:
```bash
cd client && dart run tool/run_tests.dart \
  test/services/cli/acp_adapter_discovery_test.dart \
  test/services/remote/remote_cli_readiness_adapter_test.dart
```
Expected: PASS.

- [ ] **Step 5: Analyze and commit**

```bash
cd client && flutter analyze
git add client/lib/services/cli/acp_adapter_discovery.dart \
  client/lib/services/remote/remote_cli_readiness.dart \
  client/test/services/cli/acp_adapter_discovery_test.dart
git commit -m "perf(remote): locate only the requested ACP adapter"
```

---

### Task 9: Delivery verification

**Files:**
- Verify only; no source changes unless a check fails.

- [ ] **Step 1: Run the full analyzer**

Run: `cd client && flutter analyze`
Expected: no issues.

- [ ] **Step 2: Run the targeted suites together**

```bash
cd client && dart run tool/run_tests.dart \
  test/services/chat/launch/workspace_landing_launch_gate_test.dart \
  test/services/chat/launch/session_connect_executor_test.dart \
  test/pages/home_workspace/workspace/workspace_landing_prompt_delivery_test.dart \
  test/pages/home_workspace/workspace/unbound_compose_instant_submit_test.dart \
  test/pages/home_workspace/workspace/unbound_compose_remote_acp_readiness_test.dart \
  test/pages/home_workspace/workspace/workspace_chat_pane_submit_test.dart \
  test/services/chat/conversation/compose/compose_draft_write_queue_test.dart \
  test/services/chat/conversation/compose/compose_draft_cache_test.dart \
  test/services/cli/acp_adapter_discovery_test.dart \
  test/services/remote/remote_cli_readiness_adapter_test.dart
```
Expected: all PASS.

- [ ] **Step 3: Run the full suite once (cross-cutting change)**

Run in the background: `cd client && dart run tool/run_tests.dart`
Then inspect with `cd client && dart run tool/test_status.dart --tail`.
Expected: all PASS. Fix any regression before delivery; do not skip the suite.

- [ ] **Step 4: Manual acceptance check (mobile)**

On an Android build connected to an SSH host:
1. Open a workspace landing, type a message, tap send.
2. The chat tab must open immediately and show the user bubble while the session still shows "starting".
3. If the remote CLI/adapter is missing, the tab must show the launch-error card with the missing-CLI message (no landing toast, no closed tab).
4. Type a landing draft, wait under a second, kill and reopen the app: the draft must still be there.
5. On a working host, the agent must receive the prompt exactly once.

- [ ] **Step 5: Final commit (only if Step 3 required fixes)**

```bash
git add <the files touched by the fixes>
git commit -m "fix(landing): address optimistic navigation verification findings"
```

---

## Self-Review Notes

- Spec coverage: instant navigation (Task 4 + 5), bubble at staging (Task 5), readiness cache + parallel probes (Task 1), gate moved behind navigation with tab-preserving failure (Task 2), no 10-minute ACP hang (Task 3), draft write-behind (Task 7), write ordering + no text loss (Task 6), single-CLI adapter locate (Task 8), verification (Task 9).
- Type consistency: `PreConnectCheck` is the only new cross-layer type; it is produced in Task 2 and consumed unchanged in Tasks 4/5. `markLaunchBlocked(SessionConnectJob, String)` matches between port, executor, service, and fake.
- No placeholders: every step names files, code, and commands.
