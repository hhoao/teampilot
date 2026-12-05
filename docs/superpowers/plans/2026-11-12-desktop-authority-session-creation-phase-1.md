# Desktop-Authority Session Creation — Phase 1 (Protocol & Capability Layer) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Land the session-protocol plumbing for desktop-authority session creation — capability negotiation, the typed `session.spawn` intent, the desktop headless creation entry, and the graded routing decision — without changing how sessions are created in production today.

**Architecture:** This is Plan 1 of 5 from `docs/superpowers/specs/2026-11-12-desktop-authority-session-creation-design.md`. It builds a complete, individually-verified vertical slice: `SessionSpawnRequest` (whitelisted scalars) → `SessionClient.spawnSession` → `SessionServer` → `SessionAuthority.handleIntent('session.spawn')` → `SessionControlPort.spawnSession` → `ChatSessionControlPort` (desktop hidden-tab creation). It also lands capability negotiation (`hello`/`helloAck` caps, client-side intersection) and the pure graded-routing decision `resolveSessionCreateRoute`. **Production creation stays on the current mobile self-create path**: the desktop advertises only `intent.session.spawn`, and the routing decision requires `intent.prompt.send` (+ `content.terminal.screen` for PTY) to delegate — caps that stages 2–4 add. The creation-action wiring is explicitly the cutover (stage 5, "把路由切到全量委托") and is NOT in this plan.

**Tech Stack:** Dart 3 / Flutter, `flutter_test`, `SessionByteChannel` in-memory pipe test harness, `SessionFrameDecoder`/`encodeSessionFrame`.

---

## Scope, safety, and cutover

**This plan delivers (stage 1):**

- `session_capabilities.dart`: cap name constants, `clientCapabilities`, `defaultServerCapabilities`, and the pure `resolveSessionCreateRoute` decision (full matrix).
- `session_spawn_request.dart`: typed, whitelisted `session.spawn` payload (personal sessions).
- `SessionIntent.spawnRequest` field + JSON round-trip.
- `SessionClient` saves server caps, exposes `negotiatedCaps` / `supports`, and adds `spawnSession`.
- `SessionServer` advertises the stage-1 cap set by default.
- `SessionControlPort.spawnSession` + `SessionAuthority.handleIntent('session.spawn')` returning `applied` (accepted).
- Desktop headless creation entry: `hidden` tab flag through the launch pipeline + `ChatSessionControlPort.spawnSession` + `buildDelegatedCreateRequest`.
- `session_protocol_probe.dart --spawn` for independent desktop-side verification.

**Why stage 1 changes NO production behavior (the safety gate):**

The routing decision (spec A.2) delegates only when the *negotiated intersection* contains `intent.session.spawn` + `intent.prompt.send` (ACP), plus `content.terminal.screen` (PTY). Stage 1 advertises `intent.session.spawn` on both ends and nothing else, so the intersection is exactly `{intent.session.spawn}` and `resolveSessionCreateRoute` returns `createLocally` for every session. Stages 2–4 append `intent.prompt.send` / `content.terminal.screen` to BOTH `defaultServerCapabilities` and `clientCapabilities` as those input/output loops land, which progressively turns delegation on. **Nothing in this plan wires the routing decision into `requestCreateAndOpenSession`**, so there is no dead/inert delegate branch in production code.

**Explicitly deferred (later plans; do NOT add here):**

1. **Wiring `resolveSessionCreateRoute` into `requestCreateAndOpenSession`**, the `SessionClientConnection.spawnSession` / `SessionProtocolController.spawnSession` pass-throughs, placeholder-tab staging, `session.list`-delta binding, spawn-failure fallback, `originAuthority` persistence, and the "spawn is never queued/replayed" property — all part of the cutover plan (stage 5) / stages 2–4. The low-level `SessionClient.spawnSession` is delivered here so the pass-throughs are thin additions later.
2. `intent.prompt.send`, `content.terminal.screen`, `prompt.send`, `ask.answer`, `terminal.screen` grid diff, controller lease, desktop-disconnect degradation (spec stages 2–5).
3. Team-session spawn and first-prompt delivery on the desktop — `SessionSpawnRequest` is add-only (spec B.5), so these extend the whitelist without a protocol break. `buildDelegatedCreateRequest` throws a clear `StateError` for `isPersonal: false` so it is never silently wrong.
4. `SessionControlPort.sendPrompt` / `answerAsk` (spec B.3) — added with stages 2–3.

**Reconciled spec ambiguity:** the spec conclusion's shorthand "旧版桌面 App 只委托 ACP" is refined by the authoritative capability table (A.2): ACP-only delegation requires `intent.session.spawn` + `intent.prompt.send`; a lone `intent.session.spawn` falls into "全部退回现状". This plan implements the table, not the shorthand. (Offer to issue a one-line clarifying edit to the committed spec separately; it is out of scope for this plan.)

## Global Constraints

- Never run `flutter test` directly. Always `cd client && dart run tool/run_tests.dart <paths/options>`.
- Fast inner loop: `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings`.
- Before claiming done: `cd client && flutter analyze --no-fatal-infos --no-fatal-warnings && dart run tool/run_tests.dart` (full suite, once).
- No backward-compatibility shims, deprecated re-exports, or migration adapters. Fields are add-only; delete replaced code outright.
- No `print`; diagnostics go through `AppLogger`. User-facing copy goes through l10n.
- Respect file soft limits (`services/` ~600 lines); prefer focused files.
- Commit only the files listed in each task. The working tree contains unrelated changes — do NOT stage anything else.
- `docs/superpowers/specs/2026-11-12-desktop-authority-session-creation-design.md` is the source of truth.
- New integration tests use `@Tags(['integration'])`; the tests here are unit/widget tests.

---

## File Structure

| File | Responsibility |
|---|---|
| `client/lib/services/session_protocol/session_capabilities.dart` | Cap name constants, `clientCapabilities`, `defaultServerCapabilities`, `resolveSessionCreateRoute`. |
| `client/lib/services/session_protocol/session_spawn_request.dart` | Typed, whitelisted `session.spawn` payload (scalars only). |
| `client/lib/services/session_protocol/session_models.dart` | Add `SessionIntent.spawnRequest`. |
| `client/lib/services/session_protocol/session_client.dart` | Save server caps, `negotiatedCaps`/`supports`, `spawnSession`. |
| `client/lib/services/session_protocol/session_server.dart` | Default `capabilities` → `defaultServerCapabilities`. |
| `client/lib/services/session_protocol/session_control_port.dart` | Add `spawnSession`. |
| `client/lib/services/session_protocol/session_authority.dart` | Handle `session.spawn`. |
| `client/lib/services/session_sync/spawn_create_request.dart` | Pure `buildDelegatedCreateRequest` reconstruction. |
| `client/lib/services/session_sync/chat_session_control_port.dart` | Implement `spawnSession` (desktop headless creation). |
| `client/lib/services/chat/session/session_create_request.dart` | Add `hidden`. |
| `client/lib/services/chat/session/session_open_request.dart` | Add `hidden` (+ `withSession`). |
| `client/lib/services/chat/launch/session/session_launch_coordinator.dart` | Thread `hidden` into `SessionOpenRequest`. |
| `client/lib/services/chat/launch/session/session_tab_surface_coordinator.dart` | Honor `hidden` (register tab, skip workbench UI). |
| `client/tool/session_protocol_probe.dart` | `--spawn` + negotiated hello caps. |
| `client/test/services/session_protocol/session_capabilities_test.dart` | Routing decision matrix. |
| `client/test/services/session_protocol/session_spawn_request_test.dart` | Whitelist model + intent JSON round-trip. |
| `client/test/services/session_protocol/session_authority_test.dart` | `session.spawn` authority behavior (fake updated). |
| `client/test/services/session_protocol/session_server_client_test.dart` | Caps capture + spawn round-trip (fake updated). |
| `client/test/services/session_sync/spawn_create_request_test.dart` | Pure create-request reconstruction. |
| `client/test/services/chat/launch/session_tab_surface_coordinator_test.dart` | Hidden-tab behavior. |

---

### Task 1: Capability names + graded routing decision

**Files:**
- Create: `client/lib/services/session_protocol/session_capabilities.dart`
- Test: `client/test/services/session_protocol/session_capabilities_test.dart`

**Interfaces:**
- Consumes: nothing.
- Produces: `SessionCap.*`, `baseCapabilities`, `clientCapabilities`, `defaultServerCapabilities`, `enum SessionCreateRoute`, `resolveSessionCreateRoute({required Set<String> negotiatedCaps, required bool requiresTerminalScreen})`.

- [ ] **Step 1: Write the failing test**

Create `client/test/services/session_protocol/session_capabilities_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/session_protocol/session_capabilities.dart';

void main() {
  const spawn = SessionCap.sessionSpawn;
  const prompt = SessionCap.promptSend;
  const screen = SessionCap.terminalScreen;

  test('no spawn capability always creates locally', () {
    expect(
      resolveSessionCreateRoute(
        negotiatedCaps: {...baseCapabilities, prompt, screen},
        requiresTerminalScreen: false,
      ),
      SessionCreateRoute.createLocally,
    );
  });

  test('lone spawn capability (the stage-1 state) never delegates', () {
    for (final needsScreen in [false, true]) {
      expect(
        resolveSessionCreateRoute(
          negotiatedCaps: {...baseCapabilities, spawn},
          requiresTerminalScreen: needsScreen,
        ),
        SessionCreateRoute.createLocally,
      );
    }
  });

  test('spawn+prompt delegates ACP but not PTY', () {
    expect(
      resolveSessionCreateRoute(
        negotiatedCaps: {...baseCapabilities, spawn, prompt},
        requiresTerminalScreen: false,
      ),
      SessionCreateRoute.delegateDesktop,
    );
    expect(
      resolveSessionCreateRoute(
        negotiatedCaps: {...baseCapabilities, spawn, prompt},
        requiresTerminalScreen: true,
      ),
      SessionCreateRoute.createLocally,
    );
  });

  test('spawn+prompt+screen delegates PTY too', () {
    expect(
      resolveSessionCreateRoute(
        negotiatedCaps: {...baseCapabilities, spawn, prompt, screen},
        requiresTerminalScreen: true,
      ),
      SessionCreateRoute.delegateDesktop,
    );
  });

  test('spawn+screen without prompt still creates locally', () {
    expect(
      resolveSessionCreateRoute(
        negotiatedCaps: {...baseCapabilities, spawn, screen},
        requiresTerminalScreen: false,
      ),
      SessionCreateRoute.createLocally,
    );
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

```bash
cd client && dart run tool/run_tests.dart test/services/session_protocol/session_capabilities_test.dart
```

Expected: FAIL — `session_capabilities.dart` cannot be found (URI does not exist).

- [ ] **Step 3: Write the implementation**

Create `client/lib/services/session_protocol/session_capabilities.dart`:

```dart
/// Capability names negotiated over `hello` / `helloAck`.
///
/// A capability is "live" only when BOTH peers list it: the client computes the
/// intersection of its own [clientCapabilities] and the server's advertised
/// caps. Stages 2-4 add [SessionCap.promptSend] / [SessionCap.terminalScreen]
/// to BOTH lists as the corresponding input/output loops land. Stage 1
/// advertises only [SessionCap.sessionSpawn], so the routing decision never
/// delegates in production (see [resolveSessionCreateRoute]).
abstract final class SessionCap {
  static const state = 'state';
  static const contentInvalidated = 'content.invalidated';
  static const turnCancel = 'intent.turn.cancel';
  static const attention = 'attention';
  static const sessionSpawn = 'intent.session.spawn';
  static const promptSend = 'intent.prompt.send';
  static const askAnswer = 'intent.ask.answer';
  static const terminalScreen = 'content.terminal.screen';
}

/// Capabilities every build supports, unchanged from the pre-delegation wire.
const baseCapabilities = <String>[
  SessionCap.state,
  SessionCap.contentInvalidated,
  SessionCap.turnCancel,
  SessionCap.attention,
];

/// What the mobile client declares in `hello` (stage 1).
const clientCapabilities = <String>[
  ...baseCapabilities,
  SessionCap.sessionSpawn,
];

/// What the desktop server advertises in `helloAck` (stage 1).
/// Stages 2-4 append [SessionCap.promptSend] and [SessionCap.terminalScreen]
/// here as those loops become functional; delegation turns on only when both
/// ends agree (the negotiated intersection).
const defaultServerCapabilities = <String>[
  ...baseCapabilities,
  SessionCap.sessionSpawn,
];

/// Where a new session's runtime must be created.
enum SessionCreateRoute { delegateDesktop, createLocally }

/// Graded routing decision (spec A.2). Pure so it is fully testable before the
/// cutover wires it into the creation action.
///
/// Full delegation (ACP + PTY) needs spawn + prompt + screen. ACP-only
/// delegation needs spawn + prompt. Everything else (including a lone
/// [SessionCap.sessionSpawn]) falls back to local creation, which is exactly
/// the stage-1 state: no production traffic delegates.
SessionCreateRoute resolveSessionCreateRoute({
  required Set<String> negotiatedCaps,
  required bool requiresTerminalScreen,
}) {
  final hasSpawn = negotiatedCaps.contains(SessionCap.sessionSpawn);
  final hasPrompt = negotiatedCaps.contains(SessionCap.promptSend);
  final hasScreen = negotiatedCaps.contains(SessionCap.terminalScreen);
  if (!hasSpawn || !hasPrompt) return SessionCreateRoute.createLocally;
  if (requiresTerminalScreen && !hasScreen) {
    return SessionCreateRoute.createLocally;
  }
  return SessionCreateRoute.delegateDesktop;
}
```

- [ ] **Step 4: Run the test to verify it passes**

```bash
cd client && dart run tool/run_tests.dart test/services/session_protocol/session_capabilities_test.dart
```

Expected: PASS (5 tests).

- [ ] **Step 5: Commit**

```bash
git add client/lib/services/session_protocol/session_capabilities.dart \
  client/test/services/session_protocol/session_capabilities_test.dart
git commit -m "feat(session-protocol): add capability names and graded spawn routing decision"
```

---

### Task 2: Typed `SessionSpawnRequest` + `SessionIntent.spawnRequest`

**Files:**
- Create: `client/lib/services/session_protocol/session_spawn_request.dart`
- Modify: `client/lib/services/session_protocol/session_models.dart:182-253` (`SessionIntent`)
- Test: `client/test/services/session_protocol/session_spawn_request_test.dart`

**Interfaces:**
- Consumes: nothing.
- Produces: `SessionSpawnRequest` (const ctor, `isValid`, `toJson`, `static fromJson`), `SessionIntent.spawnRequest` (`SessionSpawnRequest?`).

- [ ] **Step 1: Write the failing test**

Create `client/test/services/session_protocol/session_spawn_request_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/session_protocol/session_models.dart';
import 'package:teampilot/services/session_protocol/session_spawn_request.dart';

void main() {
  test('round-trips every whitelisted field', () {
    const request = SessionSpawnRequest(
      workspaceId: 'ws-1',
      sessionId: 's-fixed-1',
      cli: 'claude',
      provider: 'anthropic',
      model: 'opus',
      effort: 'high',
      expertKey: 'reviewer',
      presetId: 'preset-1',
      workingDirectory: '/srv/app',
      displayTitle: 'Fix bug',
      acp: true,
      acpPermission: 'ask',
      preserveWorkbenchView: true,
    );

    final decoded = SessionSpawnRequest.fromJson(request.toJson());

    expect(decoded, isNotNull);
    expect(decoded!.workspaceId, 'ws-1');
    expect(decoded.sessionId, 's-fixed-1');
    expect(decoded.cli, 'claude');
    expect(decoded.provider, 'anthropic');
    expect(decoded.model, 'opus');
    expect(decoded.effort, 'high');
    expect(decoded.expertKey, 'reviewer');
    expect(decoded.presetId, 'preset-1');
    expect(decoded.workingDirectory, '/srv/app');
    expect(decoded.displayTitle, 'Fix bug');
    expect(decoded.acp, isTrue);
    expect(decoded.acpPermission, 'ask');
    expect(decoded.preserveWorkbenchView, isTrue);
  });

  test('drops unknown keys and defaults omitted fields', () {
    final decoded = SessionSpawnRequest.fromJson({
      'workspaceId': 'ws-1',
      'sessionId': 's-2',
      'exec': 'rm -rf /', // never whitelisted
    });

    expect(decoded, isNotNull);
    expect(decoded!.isPersonal, isTrue);
    expect(decoded.acp, isFalse);
    expect(decoded.displayTitle, 'New Chat');
    expect(decoded.toJson().containsKey('exec'), isFalse);
  });

  test('rejects requests without ids', () {
    expect(SessionSpawnRequest.fromJson({'workspaceId': 'ws'}), isNull);
    expect(SessionSpawnRequest.fromJson({'sessionId': 's'}), isNull);
    expect(
      SessionSpawnRequest.fromJson({'workspaceId': '', 'sessionId': 's'}),
      isNull,
    );
  });

  test('SessionIntent carries the spawn payload over JSON', () {
    const request = SessionSpawnRequest(
      workspaceId: 'ws-1',
      sessionId: 's-3',
      acp: true,
    );
    final intent = SessionIntent(
      id: 'i1',
      op: 'session.spawn',
      sessionId: request.sessionId,
      workspaceId: request.workspaceId,
      spawnRequest: request,
      expectedEpoch: 7,
    );

    final decoded = SessionIntent.fromJson(intent.toJson());

    expect(decoded, isNotNull);
    expect(decoded!.op, 'session.spawn');
    expect(decoded.spawnRequest?.sessionId, 's-3');
    expect(decoded.spawnRequest?.acp, isTrue);
    expect(decoded.expectedEpoch, 7);
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

```bash
cd client && dart run tool/run_tests.dart test/services/session_protocol/session_spawn_request_test.dart
```

Expected: FAIL — `session_spawn_request.dart` cannot be found.

- [ ] **Step 3: Write the model**

Create `client/lib/services/session_protocol/session_spawn_request.dart`:

```dart
/// Typed, whitelisted `session.spawn` payload.
///
/// Lives in `services/session_protocol/` so authority and client share it
/// without importing ChatCubit or the chat launch models. Never carries a
/// `SessionCreateRequest`; the authority reconstructs one from these scalars.
/// Fields are add-only (spec B.5). Stage 1 covers personal sessions; team /
/// first-prompt fields are added by the cutover plan.
final class SessionSpawnRequest {
  const SessionSpawnRequest({
    required this.workspaceId,
    required this.sessionId,
    this.isPersonal = true,
    this.cli,
    this.provider = '',
    this.model = '',
    this.effort = '',
    this.expertKey = '',
    this.presetId = '',
    this.workingDirectory,
    this.displayTitle = 'New Chat',
    this.acp = false,
    this.acpPermission,
    this.preserveWorkbenchView = false,
  });

  final String workspaceId;
  final String sessionId;
  final bool isPersonal;
  final String? cli;
  final String provider;
  final String model;
  final String effort;
  final String expertKey;
  final String presetId;
  final String? workingDirectory;
  final String displayTitle;
  final bool acp;
  final String? acpPermission;
  final bool preserveWorkbenchView;

  bool get isValid =>
      workspaceId.trim().isNotEmpty && sessionId.trim().isNotEmpty;

  Map<String, Object?> toJson() => {
    'workspaceId': workspaceId,
    'sessionId': sessionId,
    'isPersonal': isPersonal,
    if (cli != null) 'cli': cli,
    if (provider.isNotEmpty) 'provider': provider,
    if (model.isNotEmpty) 'model': model,
    if (effort.isNotEmpty) 'effort': effort,
    if (expertKey.isNotEmpty) 'expertKey': expertKey,
    if (presetId.isNotEmpty) 'presetId': presetId,
    if (workingDirectory != null) 'workingDirectory': workingDirectory,
    'displayTitle': displayTitle,
    'acp': acp,
    if (acpPermission != null) 'acpPermission': acpPermission,
    'preserveWorkbenchView': preserveWorkbenchView,
  };

  static SessionSpawnRequest? fromJson(Object? json) {
    if (json is! Map) return null;
    final m = <String, Object?>{
      for (final entry in json.entries) entry.key.toString(): entry.value,
    };
    final workspaceId = m['workspaceId'];
    final sessionId = m['sessionId'];
    if (workspaceId is! String || sessionId is! String) return null;
    final request = SessionSpawnRequest(
      workspaceId: workspaceId,
      sessionId: sessionId,
      isPersonal: m['isPersonal'] is bool ? m['isPersonal'] as bool : true,
      cli: m['cli'] is String ? m['cli'] as String : null,
      provider: m['provider'] is String ? m['provider'] as String : '',
      model: m['model'] is String ? m['model'] as String : '',
      effort: m['effort'] is String ? m['effort'] as String : '',
      expertKey: m['expertKey'] is String ? m['expertKey'] as String : '',
      presetId: m['presetId'] is String ? m['presetId'] as String : '',
      workingDirectory: m['workingDirectory'] is String
          ? m['workingDirectory'] as String
          : null,
      displayTitle: m['displayTitle'] is String
          ? m['displayTitle'] as String
          : 'New Chat',
      acp: m['acp'] == true,
      acpPermission: m['acpPermission'] is String
          ? m['acpPermission'] as String
          : null,
      preserveWorkbenchView: m['preserveWorkbenchView'] == true,
    );
    return request.isValid ? request : null;
  }
}
```

- [ ] **Step 4: Add `spawnRequest` to `SessionIntent`**

In `client/lib/services/session_protocol/session_models.dart`, add the import near the top:

```dart
import 'session_spawn_request.dart';
```

Update the `SessionIntent` doc comment and constructor/field list (currently lines 182-210). Replace the whole `SessionIntent` declaration with:

```dart
/// Typed control request. Supported ops: `turn.cancel`, `session.refresh`,
/// `session.create`, `session.spawn`, `session.remove`.
final class SessionIntent {
  const SessionIntent({
    required this.id,
    required this.op,
    required this.sessionId,
    this.memberId = '',
    this.workspaceId = '',
    this.sessionListEntry,
    this.spawnRequest,
    this.expectedEpoch,
    this.expectedTurnId,
    this.deadline,
  });

  final String id;
  final String op;
  final String sessionId;
  final String memberId;

  /// Workspace-scoped ops (for example `session.refresh`) target this id
  /// instead of a running session.
  final String workspaceId;

  /// `SessionListEntry.toJson()` for `session.create`.
  final Map<String, Object?>? sessionListEntry;

  /// Whitelisted creation payload for `session.spawn`.
  final SessionSpawnRequest? spawnRequest;
  final int? expectedEpoch;
  final String? expectedTurnId;
  final DateTime? deadline;

  Map<String, Object?> toJson() => {
    'id': id,
    'op': op,
    'sessionId': sessionId,
    'memberId': memberId,
    if (workspaceId.isNotEmpty) 'workspaceId': workspaceId,
    if (sessionListEntry != null) 'session': sessionListEntry,
    if (spawnRequest != null) 'spawn': spawnRequest!.toJson(),
    if (expectedEpoch != null) 'expectedEpoch': expectedEpoch,
    if (expectedTurnId != null) 'expectedTurnId': expectedTurnId,
    if (deadline != null) 'deadline': deadline!.toUtc().toIso8601String(),
  };

  static SessionIntent? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final op = json['op'];
    final sessionId = json['sessionId'];
    if (id is! String || op is! String || sessionId is! String) return null;
    final memberId = json['memberId'];
    final workspaceId = json['workspaceId'];
    final session = json['session'];
    final spawn = json['spawn'];
    final expectedEpoch = json['expectedEpoch'];
    final expectedTurnId = json['expectedTurnId'];
    final deadline = json['deadline'];
    return SessionIntent(
      id: id,
      op: op,
      sessionId: sessionId,
      memberId: memberId is String ? memberId : '',
      workspaceId: workspaceId is String ? workspaceId : '',
      sessionListEntry: session is Map
          ? {
              for (final entry in session.entries)
                entry.key.toString(): entry.value,
            }
          : null,
      spawnRequest: SessionSpawnRequest.fromJson(spawn),
      expectedEpoch: expectedEpoch is num ? expectedEpoch.toInt() : null,
      expectedTurnId: expectedTurnId is String ? expectedTurnId : null,
      deadline: deadline is String ? DateTime.tryParse(deadline) : null,
    );
  }
}
```

- [ ] **Step 5: Run the test to verify it passes**

```bash
cd client && dart run tool/run_tests.dart test/services/session_protocol/session_spawn_request_test.dart
```

Expected: PASS (4 tests).

- [ ] **Step 6: Commit**

```bash
git add client/lib/services/session_protocol/session_spawn_request.dart \
  client/lib/services/session_protocol/session_models.dart \
  client/test/services/session_protocol/session_spawn_request_test.dart
git commit -m "feat(session-protocol): add typed session.spawn request and intent payload"
```

---

### Task 3: Hidden-tab plumbing + delegated create-request builder

**Files:**
- Modify: `client/lib/services/chat/session/session_create_request.dart` (`hidden`)
- Modify: `client/lib/services/chat/session/session_open_request.dart` (`hidden` + `withSession`)
- Modify: `client/lib/services/chat/launch/session/session_launch_coordinator.dart:217-241` (thread `hidden`)
- Modify: `client/lib/services/chat/launch/session/session_tab_surface_coordinator.dart` (honor `hidden`)
- Create: `client/lib/services/session_sync/spawn_create_request.dart`
- Test: `client/test/services/session_sync/spawn_create_request_test.dart`
- Test: `client/test/services/chat/launch/session_tab_surface_coordinator_test.dart` (hidden case)

**Interfaces:**
- Consumes: `SessionSpawnRequest` (Task 2).
- Produces: `bool hidden` on both request models; `SessionCreateRequest buildDelegatedCreateRequest({required SessionSpawnRequest request, required Workspace workspace})`.

- [ ] **Step 1: Write the failing tests**

Create `client/test/services/session_sync/spawn_create_request_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/launch_security_policy.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/services/session_protocol/session_spawn_request.dart';
import 'package:teampilot/services/session_sync/spawn_create_request.dart';

void main() {
  final workspace = Workspace(
    workspaceId: 'ws-1',
    folders: const [WorkspaceFolder(path: '/tmp')],
    createdAt: 1,
  );

  test('reconstructs a hidden personal create request from the whitelist', () {
    const request = SessionSpawnRequest(
      workspaceId: 'ws-1',
      sessionId: 's-fixed-1',
      cli: 'claude',
      provider: 'anthropic',
      model: 'opus',
      workingDirectory: '/srv/app',
      displayTitle: 'Fix bug',
      acp: true,
      acpPermission: 'ask',
    );

    final create = buildDelegatedCreateRequest(
      request: request,
      workspace: workspace,
    );

    expect(create.workspace.workspaceId, 'ws-1');
    expect(create.isPersonal, isTrue);
    expect(create.cli, CliTool.claude);
    expect(create.simpleIdentity?.provider, 'anthropic');
    expect(create.simpleIdentity?.model, 'opus');
    expect(create.workingDirectory, '/srv/app');
    expect(create.emptyDisplayTitleFallback, 'Fix bug');
    expect(create.fixedSessionId, 's-fixed-1');
    expect(create.acp, isTrue);
    expect(create.acpPermission, LaunchSecurityPolicy.ask);
    expect(create.hidden, isTrue);
  });

  test('defaults to fullAccess and claude when identity is omitted', () {
    final create = buildDelegatedCreateRequest(
      request: const SessionSpawnRequest(
        workspaceId: 'ws-1',
        sessionId: 's-2',
      ),
      workspace: workspace,
    );

    expect(create.acpPermission, LaunchSecurityPolicy.fullAccess);
    expect(create.simpleIdentity?.cli, CliTool.claude);
  });

  test('team spawn is explicitly deferred', () {
    expect(
      () => buildDelegatedCreateRequest(
        request: const SessionSpawnRequest(
          workspaceId: 'ws-1',
          sessionId: 's-3',
          isPersonal: false,
        ),
        workspace: workspace,
      ),
      throwsStateError,
    );
  });
}
```

Add the following test to the `surfaceNewTab` group in `client/test/services/chat/launch/session_tab_surface_coordinator_test.dart` (after the `'feeds preview: true ...'` test):

```dart
    test('hidden request registers the tab but never surfaces it', () {
      final result = coordinator.surfaceNewTab(
        request: SessionOpenRequest(
          session: session,
          workspace: workspace,
          connectImmediately: true,
          hidden: true,
        ),
        session: session,
        workspace: workspace,
        connect: true,
      );

      // Authority-owned: the tab is open in the store so activity/cancel work.
      expect(tabStore.getOpenTabBySessionId('sess-new'), isNotNull);
      // But it never enters the workbench UI.
      expect(openedCalls, isEmpty);
      expect(host.podViews['sess-new'], isNull);
      expect(result.connect, isTrue);
    });
```

- [ ] **Step 2: Run the tests to verify they fail**

```bash
cd client && dart run tool/run_tests.dart \
  test/services/session_sync/spawn_create_request_test.dart \
  test/services/chat/launch/session_tab_surface_coordinator_test.dart
```

Expected: FAIL — `spawn_create_request.dart` cannot be found, and `hidden` is not a named parameter / field.

- [ ] **Step 3: Add `hidden` to the request models**

In `client/lib/services/chat/session/session_create_request.dart`, add to the constructor parameter list (after `this.acpPermission = LaunchSecurityPolicy.fullAccess,`):

```dart
    this.hidden = false,
```

and add the field near the end of the class:

```dart
  /// Desktop-authority spawn only: register the tab as authority-owned without
  /// surfacing it in the workbench UI (spec B.4 hidden tab).
  final bool hidden;
```

In `client/lib/services/chat/session/session_open_request.dart`, add to the constructor parameter list (after `this.firstPrompt,`):

```dart
    this.hidden = false,
```

add the field:

```dart
  /// When true, the tab is registered (authority-owned) but not surfaced in the
  /// workbench UI. Used by desktop-side delegated creation.
  final bool hidden;
```

and add `hidden: hidden,` to the `SessionOpenRequest(...)` returned by `withSession` (currently lines 76-93).

- [ ] **Step 4: Thread `hidden` through the launch coordinator**

In `client/lib/services/chat/launch/session/session_launch_coordinator.dart`, in `createAndOpen` (the `SessionOpenRequest(...)` built at lines 217-239), add:

```dart
        hidden: request.hidden,
```

right after `preserveWorkbenchView: request.preserveWorkbenchView,`.

- [ ] **Step 5: Honor `hidden` in the surface coordinator**

In `client/lib/services/chat/launch/session/session_tab_surface_coordinator.dart`:

In `surfaceExistingTab`, wrap the three UI-surfacing calls (currently lines 95-109) in `if (!request.hidden)`:

```dart
    if (!request.hidden) {
      onSessionTabOpened?.call(
        existing.workspaceId,
        session.sessionId,
        preview:
            request.preview ??
            (!request.connectImmediately && !existing.isRunning),
        activate: true,
      );
      _host.refreshActiveWorkspaceTabs();
      // Terminal-less ACP sessions have no terminal view at all — never switch.
      if (request.connectImmediately &&
          !request.preserveWorkbenchView &&
          !isAcpChatSession(session)) {
        _host.setPodView(existing.sessionId, SessionWorkbenchView.terminal);
      }
    }
```

Keep the `sessionConnectAlreadyScheduled` / generation / `assignSelectedMember` / `onSessionTabOpened` ordering intact; only the block above moves inside the guard.

In `surfaceNewTab`, wrap the corresponding calls (currently lines 153-165):

```dart
    if (!request.hidden) {
      onSessionTabOpened?.call(
        session.workspaceId,
        tab.sessionId,
        preview: request.preview ?? !request.connectImmediately,
        activate: true,
      );
      _host.refreshActiveWorkspaceTabs();
      // Terminal-less ACP sessions have no terminal view at all — never switch.
      if (request.connectImmediately &&
          !request.preserveWorkbenchView &&
          !isAcpChatSession(session)) {
        _host.setPodView(tab.sessionId, SessionWorkbenchView.terminal);
      }
    }
```

`_tabStore.registerSession(tab)`, `_host.sessionRuntime.ensureIdleWatch()`, and the generation bump stay OUTSIDE the guard (the hidden tab must be authority-owned).

- [ ] **Step 6: Write the pure builder**

Create `client/lib/services/session_sync/spawn_create_request.dart`:

```dart
import '../../models/launch_security_policy.dart';
import '../../models/simple_launch_identity.dart';
import '../../models/team_config.dart';
import '../../models/workspace.dart';
import '../chat/session/session_create_request.dart';
import '../session_protocol/session_spawn_request.dart';

/// Reconstructs a desktop-side create request from a [SessionSpawnRequest].
///
/// Stage 1 covers personal sessions; team / first-prompt fields are added by
/// the cutover plan. A hidden tab keeps `ChatSessionActivitySource` authority
/// ownership without entering the workbench UI (spec B.4).
SessionCreateRequest buildDelegatedCreateRequest({
  required SessionSpawnRequest request,
  required Workspace workspace,
}) {
  if (!request.isPersonal) {
    throw StateError('team session spawn is deferred to the cutover plan');
  }
  final cli = CliTool.tryParse(request.cli);
  return SessionCreateRequest(
    workspace: workspace,
    isPersonal: true,
    cli: cli,
    simpleIdentity: SimpleLaunchIdentity(
      cli: cli ?? CliTool.claude,
      provider: request.provider,
      model: request.model,
      effort: request.effort,
      expertKey: request.expertKey,
      presetId: request.presetId,
    ),
    workingDirectory: request.workingDirectory,
    emptyDisplayTitleFallback: request.displayTitle,
    fixedSessionId: request.sessionId,
    preserveWorkbenchView: request.preserveWorkbenchView,
    acp: request.acp,
    acpPermission: acpPermissionFromJson(request.acpPermission),
    hidden: true,
  );
}
```

- [ ] **Step 7: Run the tests to verify they pass**

```bash
cd client && dart run tool/run_tests.dart \
  test/services/session_sync/spawn_create_request_test.dart \
  test/services/chat/launch/session_tab_surface_coordinator_test.dart
```

Expected: PASS. The hidden-tab test registers the tab but records no `openedCalls` / no pod view. Existing surface tests still pass (default `hidden: false`).

- [ ] **Step 8: Commit**

```bash
git add client/lib/services/chat/session/session_create_request.dart \
  client/lib/services/chat/session/session_open_request.dart \
  client/lib/services/chat/launch/session/session_launch_coordinator.dart \
  client/lib/services/chat/launch/session/session_tab_surface_coordinator.dart \
  client/lib/services/session_sync/spawn_create_request.dart \
  client/test/services/session_sync/spawn_create_request_test.dart \
  client/test/services/chat/launch/session_tab_surface_coordinator_test.dart
git commit -m "feat(session): add hidden-tab plumbing and delegated create-request builder"
```

---

### Task 4: `session.spawn` authority slice (interface + handler + adapters + fakes)

**Files:**
- Modify: `client/lib/services/session_protocol/session_control_port.dart` (add `spawnSession`)
- Modify: `client/lib/services/session_protocol/session_authority.dart` (handle `session.spawn`)
- Modify: `client/lib/services/session_sync/chat_session_control_port.dart` (implement `spawnSession`)
- Modify: `client/test/services/session_protocol/session_authority_test.dart` (fake + tests)
- Modify: `client/test/services/session_protocol/session_server_client_test.dart` (fake only; spawn round-trip test is Task 5)

**Interfaces:**
- Consumes: `SessionSpawnRequest` (Task 2), `buildDelegatedCreateRequest` (Task 3).
- Produces: `Future<void> SessionControlPort.spawnSession(SessionSpawnRequest)`.

> Adding a method to `SessionControlPort` forces every implementer to update in THIS task so the tree keeps compiling. Do not run the full suite between Steps 3-6; run the targeted authority test at Step 7.

- [ ] **Step 1: Write the failing authority tests**

In `client/test/services/session_protocol/session_authority_test.dart`:

Add the import:

```dart
import 'package:teampilot/services/session_protocol/session_spawn_request.dart';
```

Replace the `_Control` fake entirely with this (it keeps every existing override and adds the `spawns` recorder, an injectable error, and `spawnSession`):

```dart
final class _Control implements SessionControlPort {
  int cancels = 0;
  final List<String> refreshes = [];
  final List<Map<String, Object?>> adopted = [];
  final List<String> removed = [];
  final List<SessionSpawnRequest> spawns = [];
  Object? spawnError;

  @override
  Future<void> cancelTurn({
    required String sessionId,
    required String memberId,
  }) async {
    cancels++;
  }

  @override
  Future<void> refreshWorkspaceSessions(String workspaceId) async {
    refreshes.add(workspaceId);
  }

  @override
  Future<void> adoptSession({
    required String workspaceId,
    required Map<String, Object?> entry,
  }) async {
    adopted.add(entry);
  }

  @override
  Future<void> removeSession({
    required String workspaceId,
    required String sessionId,
  }) async {
    removed.add(sessionId);
  }

  @override
  Future<void> spawnSession(SessionSpawnRequest request) async {
    if (spawnError != null) throw spawnError!;
    spawns.add(request);
  }
}
```

Add these tests before `test('stale epoch is rejected', ...)`:

```dart
  test('session.spawn delegates to the control port and returns applied',
      () async {
    const request = SessionSpawnRequest(
      workspaceId: 'ws-1',
      sessionId: 's-spawn',
      acp: true,
    );

    final result = await authority.handleIntent(
      const SessionIntent(
        id: 'sp1',
        op: 'session.spawn',
        sessionId: 's-spawn',
        workspaceId: 'ws-1',
        spawnRequest: request,
        expectedEpoch: 7,
      ),
    );

    expect(result.status, SessionIntentStatus.applied);
    expect(control.spawns, hasLength(1));
    expect(control.spawns.single.sessionId, 's-spawn');
    expect(control.spawns.single.acp, isTrue);
  });

  test('session.spawn without a request is rejected', () async {
    final result = await authority.handleIntent(
      const SessionIntent(
        id: 'sp1',
        op: 'session.spawn',
        sessionId: 's-spawn',
      ),
    );

    expect(result.status, SessionIntentStatus.rejected);
    expect(result.code, 'spawn_request_required');
    expect(control.spawns, isEmpty);
  });

  test('session.spawn honors epoch and deadline guards', () async {
    const request = SessionSpawnRequest(
      workspaceId: 'ws-1',
      sessionId: 's',
    );
    final stale = await authority.handleIntent(
      const SessionIntent(
        id: 'sp',
        op: 'session.spawn',
        sessionId: 's',
        spawnRequest: request,
        expectedEpoch: 6,
      ),
    );
    expect(stale.code, 'authority_moved');

    final expired = await authority.handleIntent(
      SessionIntent(
        id: 'sp',
        op: 'session.spawn',
        sessionId: 's',
        spawnRequest: request,
        deadline:
            DateTime.now().toUtc().subtract(const Duration(seconds: 1)),
      ),
    );
    expect(expired.status, SessionIntentStatus.expired);
    expect(control.spawns, isEmpty);
  });

  test('session.spawn surfaces control failures', () async {
    control.spawnError = StateError('disk full');

    final result = await authority.handleIntent(
      const SessionIntent(
        id: 'sp1',
        op: 'session.spawn',
        sessionId: 's-spawn',
        workspaceId: 'ws-1',
        spawnRequest: SessionSpawnRequest(
          workspaceId: 'ws-1',
          sessionId: 's-spawn',
        ),
      ),
    );

    expect(result.status, SessionIntentStatus.rejected);
    expect(result.code, 'control_failed');
  });
```

- [ ] **Step 2: Run the test to verify it fails**

```bash
cd client && dart run tool/run_tests.dart test/services/session_protocol/session_authority_test.dart
```

Expected: FAIL — `SessionControlPort` has no `spawnSession` (compile error) / `spawn_request_required` never returned.

- [ ] **Step 3: Extend `SessionControlPort`**

In `client/lib/services/session_protocol/session_control_port.dart`, add the import:

```dart
import 'session_spawn_request.dart';
```

and add to the interface (after `removeSession`):

```dart
  /// Creates, persists and connects a session owned by this authority from a
  /// typed, whitelisted [request]. Returns once the launch is staged (accepted);
  /// the session-list row is broadcast by the desktop's normal creation path.
  Future<void> spawnSession(SessionSpawnRequest request);
```

- [ ] **Step 4: Add the `session.spawn` handler in `SessionAuthority`**

In `client/lib/services/session_protocol/session_authority.dart`, insert this block immediately after the `session.create` block (after line 245, before `if (intent.op == 'session.remove')`). `request` is inferred as `SessionSpawnRequest?` from `intent.spawnRequest`; its type is reachable through `session_control_port.dart`, so no new import is needed in this file (avoid an unused-import warning):

```dart
    if (intent.op == 'session.spawn') {
      final request = intent.spawnRequest;
      if (request == null || !request.isValid) {
        return SessionIntentResult(
          id: intent.id,
          status: SessionIntentStatus.rejected,
          epoch: epoch,
          code: 'spawn_request_required',
        );
      }
      try {
        await _controlPort.spawnSession(request);
        // No publishSessionList here: the desktop's normal creation pipeline
        // fires onSessionCreated -> publishSessionList, which broadcasts the row
        // to the originating client as a `session.list` delta (spec B.1 / A.3).
        // Publishing again would double-broadcast. `applied` means "accepted";
        // the row may arrive later / out of order.
        return SessionIntentResult(
          id: intent.id,
          status: SessionIntentStatus.applied,
          epoch: epoch,
          revision: _revisions[intent.sessionId] ?? 0,
        );
      } on Object catch (error, stackTrace) {
        appLogger.w(
          '[session-authority] session.spawn failed '
          'workspace=${request.workspaceId} session=${request.sessionId}',
          error: error,
          stackTrace: stackTrace,
        );
        return SessionIntentResult(
          id: intent.id,
          status: SessionIntentStatus.rejected,
          epoch: epoch,
          code: 'control_failed',
          message: '$error',
        );
      }
    }
```

- [ ] **Step 5: Implement `spawnSession` in `ChatSessionControlPort`**

In `client/lib/services/session_sync/chat_session_control_port.dart`, add imports:

```dart
import '../session_protocol/session_spawn_request.dart';
import 'spawn_create_request.dart';
```

and add the override (after `cancelTurn`):

```dart
  @override
  Future<void> spawnSession(SessionSpawnRequest request) async {
    final workspaceId = request.workspaceId.trim();
    if (!_chat.state.workspaces.any((w) => w.workspaceId == workspaceId)) {
      await _chat.refreshWorkspaceFromHome(workspaceId);
    }
    final workspace = _chat.state.workspaces
        .where((w) => w.workspaceId == workspaceId)
        .firstOrNull;
    if (workspace == null) {
      throw StateError('spawn workspace not found: $workspaceId');
    }
    await _chat.requestCreateAndOpenSession(
      buildDelegatedCreateRequest(request: request, workspace: workspace),
    );
  }
```

- [ ] **Step 6: Update the `_Control` fake in `session_server_client_test.dart`**

In `client/test/services/session_protocol/session_server_client_test.dart`, add the import:

```dart
import 'package:teampilot/services/session_protocol/session_spawn_request.dart';
```

and add the same recorder + override to its `_Control` fake (identical shape to Step 1, with `spawns`/`spawnError`/`spawnSession`). This keeps the interface satisfied for Task 5's round-trip test.

- [ ] **Step 7: Run the authority test to verify it passes**

```bash
cd client && dart run tool/run_tests.dart test/services/session_protocol/session_authority_test.dart
```

Expected: PASS (existing 12 + 4 new = 16 tests). Existing assertions (`session.create` adoption, `session.remove`, epoch/deadline, unknown op) are unchanged.

- [ ] **Step 8: Commit**

```bash
git add client/lib/services/session_protocol/session_control_port.dart \
  client/lib/services/session_protocol/session_authority.dart \
  client/lib/services/session_sync/chat_session_control_port.dart \
  client/test/services/session_protocol/session_authority_test.dart \
  client/test/services/session_protocol/session_server_client_test.dart
git commit -m "feat(session-protocol): handle session.spawn intent on the desktop authority"
```

---

### Task 5: Client capability negotiation + `SessionClient.spawnSession` + server default caps

**Files:**
- Modify: `client/lib/services/session_protocol/session_client.dart`
- Modify: `client/lib/services/session_protocol/session_server.dart:19-24` (default caps)
- Test: `client/test/services/session_protocol/session_server_client_test.dart` (caps capture + spawn round-trip)

**Interfaces:**
- Consumes: `clientCapabilities`, `defaultServerCapabilities` (Task 1), `SessionSpawnRequest` (Task 2), `SessionIntent.spawnRequest` (Task 2).
- Produces: `SessionClient.serverCaps`, `SessionClient.negotiatedCaps`, `SessionClient.supports(String)`, `SessionClient.spawnSession(SessionSpawnRequest)`.

- [ ] **Step 1: Write the failing tests**

Add the import to `client/test/services/session_protocol/session_server_client_test.dart`:

```dart
import 'package:teampilot/services/session_protocol/session_capabilities.dart';
```

Add these two tests at the end of `main()` (after the `'client cancel is a noop ...'` test). They reuse the existing `_Pipe`, `_Control`, `_Channel`, `_waitFor`, `_seat` harness:

```dart
  test('client captures the server-negotiated caps', () async {
    final pipe = _Pipe();
    final control = _Control();
    final authority = SessionAuthority(
      authorityId: 'desk',
      controlPort: control,
      epoch: 7,
    );
    final server = SessionServer(
      channel: pipe.server,
      authority: authority,
      deviceId: 'desk',
    );
    final client = SessionClient(channel: pipe.client, deviceId: 'phone');

    await server.start();
    await client.start();
    await _waitFor(() => client.isReady);

    expect(client.serverCaps, contains(SessionCap.sessionSpawn));
    expect(client.negotiatedCaps, contains(SessionCap.sessionSpawn));
    expect(client.supports(SessionCap.sessionSpawn), isTrue);
    // Stage 1 does not advertise the input/output caps, so no delegation.
    expect(client.negotiatedCaps, isNot(contains(SessionCap.promptSend)));
    expect(client.negotiatedCaps, isNot(contains(SessionCap.terminalScreen)));

    await client.close();
    await server.stop();
    await authority.dispose();
  });

  test('client.spawnSession reaches the authority and returns applied',
      () async {
    final pipe = _Pipe();
    final control = _Control();
    final authority = SessionAuthority(
      authorityId: 'desk',
      controlPort: control,
      epoch: 7,
    );
    final server = SessionServer(
      channel: pipe.server,
      authority: authority,
      deviceId: 'desk',
    );
    final client = SessionClient(channel: pipe.client, deviceId: 'phone');

    await server.start();
    await client.start();
    await _waitFor(() => client.isReady);

    const request = SessionSpawnRequest(
      workspaceId: 'ws-1',
      sessionId: 's-spawn',
      cli: 'claude',
      acp: true,
    );
    final result = await client.spawnSession(request);

    expect(result.status, SessionIntentStatus.applied);
    expect(control.spawns, hasLength(1));
    expect(control.spawns.single.sessionId, 's-spawn');
    expect(control.spawns.single.acp, isTrue);
    expect(control.spawns.single.cli, 'claude');

    await client.close();
    await server.stop();
    await authority.dispose();
  });
```

- [ ] **Step 2: Run the test to verify it fails**

```bash
cd client && dart run tool/run_tests.dart test/services/session_protocol/session_server_client_test.dart
```

Expected: FAIL — `spawnSession`, `serverCaps`, `negotiatedCaps`, `supports` are not defined on `SessionClient`.

- [ ] **Step 3: Implement client caps + `spawnSession`**

In `client/lib/services/session_protocol/session_client.dart`, add imports:

```dart
import 'session_capabilities.dart';
import 'session_spawn_request.dart';
```

Add the field after `int? _epoch;` (line 76):

```dart
  Set<String> _serverCaps = const <String>{};
```

Add getters after `int? get epoch => _epoch;` (line 78):

```dart
  /// Caps advertised by the server in `helloAck`.
  Set<String> get serverCaps => _serverCaps;

  /// Intersection of what this build supports and what the server advertises.
  /// Empty until [isReady].
  Set<String> get negotiatedCaps => _ready
      ? clientCapabilities.toSet().intersection(_serverCaps)
      : const <String>{};

  bool supports(String cap) => negotiatedCaps.contains(cap);
```

In `start()`, replace the hard-coded `'caps'` list (lines 110-115) with:

```dart
        'caps': clientCapabilities,
```

In `close()`, reset the caps so a reconnect never observes stale negotiation — add after `_helloTimer?.cancel();` (line 123):

```dart
    _serverCaps = const <String>{};
```

In the `helloAck` case of `_onEnvelope` (lines 270-275), parse caps:

```dart
      case SessionMessageType.helloAck:
        _ready = true;
        _helloTimer?.cancel();
        final epoch = envelope.body['epoch'];
        _epoch = epoch is num ? epoch.toInt() : null;
        final caps = envelope.body['caps'];
        _serverCaps = caps is List
            ? {for (final c in caps) if (c is String) c}
            : const <String>{};
        callbacks.onReady?.call();
        break;
```

Add `spawnSession` next to `createSession` (after line 175):

```dart
  Future<SessionIntentResult> spawnSession(SessionSpawnRequest request) =>
      _sendIntent(
        op: 'session.spawn',
        sessionId: request.sessionId,
        memberId: '',
        workspaceId: request.workspaceId,
        spawnRequest: request,
      );
```

Add the parameter to `_sendIntent` (signature at lines 187-194) and pass it to `SessionIntent`:

```dart
  Future<SessionIntentResult> _sendIntent({
    required String op,
    required String sessionId,
    required String memberId,
    String workspaceId = '',
    Map<String, Object?>? sessionListEntry,
    SessionSpawnRequest? spawnRequest,
    String? expectedTurnId,
  }) async {
    if (_closed) {
      return const SessionIntentResult(
        id: '',
        status: SessionIntentStatus.rejected,
        code: 'disconnected',
      );
    }
    final id = 'intent-${++_intentSeq}';
    final intent = SessionIntent(
      id: id,
      op: op,
      sessionId: sessionId,
      memberId: memberId,
      workspaceId: workspaceId,
      sessionListEntry: sessionListEntry,
      spawnRequest: spawnRequest,
      expectedEpoch: _epoch,
      expectedTurnId: expectedTurnId,
      deadline: DateTime.now().toUtc().add(intentTimeout),
    );
    final completer = Completer<SessionIntentResult>();
    _pending[id] = completer;
    _pendingTimers[id] = Timer(intentTimeout, () {
      if (completer.isCompleted) return;
      completer.complete(
        SessionIntentResult(
          id: id,
          status: SessionIntentStatus.expired,
          code: 'timeout',
        ),
      );
      _pending.remove(id);
    });
    _send(
      SessionMessageType.intent,
      channel: SessionChannel.control,
      corr: id,
      body: intent.toJson(),
    );
    final result = await completer.future;
    _pendingTimers.remove(id)?.cancel();
    return result;
  }
```

- [ ] **Step 4: Set the server default caps**

In `client/lib/services/session_protocol/session_server.dart`, add the import:

```dart
import 'session_capabilities.dart';
```

and change the constructor default (lines 19-24) to:

```dart
    this.capabilities = defaultServerCapabilities,
```

- [ ] **Step 5: Run the test to verify it passes**

```bash
cd client && dart run tool/run_tests.dart test/services/session_protocol/session_server_client_test.dart
```

Expected: PASS (existing 2 + 2 new = 4 tests). The original `'server and client exchange snapshot, delta, intent and attention'` assertions are unchanged.

- [ ] **Step 6: Commit**

```bash
git add client/lib/services/session_protocol/session_client.dart \
  client/lib/services/session_protocol/session_server.dart \
  client/test/services/session_protocol/session_server_client_test.dart
git commit -m "feat(session-protocol): negotiate caps and add client spawnSession"
```

---

### Task 6: Probe `--spawn`

**Files:**
- Modify: `client/tool/session_protocol_probe.dart`

**Interfaces:**
- Consumes: `clientCapabilities`, `SessionSpawnRequest`, `SessionIntent.spawnRequest`.

- [ ] **Step 1: Update the probe**

In `client/tool/session_protocol_probe.dart`, add imports:

```dart
import 'package:teampilot/services/session_protocol/session_capabilities.dart';
import 'package:teampilot/services/session_protocol/session_spawn_request.dart';
```

Update the doc-comment usage block to mention the new flag:

```dart
/// dart run tool/session_protocol_probe.dart --spawn <sessionId> --workspace <workspaceId>
```

Add option parsing after line 32:

```dart
  final spawnSession = _option(args, '--spawn');
  final spawnWorkspace = _option(args, '--workspace') ?? 'ws-1';
```

In the `helloAck` case (line 80-83), print caps too:

```dart
          case SessionMessageType.helloAck:
            final epoch = (envelope.body['epoch'] as num?)?.toInt();
            stdout.writeln(
              'helloAck epoch=$epoch caps=${envelope.body['caps']}',
            );
            if (!ready.isCompleted) ready.complete(epoch);
```

Replace the `hello` caps list (lines 189-194) with:

```dart
      'caps': clientCapabilities,
```

Add the spawn block after the `if (cancelSession != null ...)` block (after line 231), before `stdout.writeln('watching ...')`. `--spawn` and `--cancel` are alternatives (the probe completes a single `result`); use one at a time:

```dart
  if (spawnSession != null && spawnSession.trim().isNotEmpty) {
    final id = 'probe-spawn-1';
    send(
      SessionMessageType.intent,
      corr: id,
      body: SessionIntent(
        id: id,
        op: 'session.spawn',
        sessionId: spawnSession.trim(),
        workspaceId: spawnWorkspace.trim(),
        spawnRequest: SessionSpawnRequest(
          workspaceId: spawnWorkspace.trim(),
          sessionId: spawnSession.trim(),
          isPersonal: true,
          cli: 'claude',
        ),
        expectedEpoch: epoch,
        deadline: DateTime.now().toUtc().add(const Duration(seconds: 5)),
      ).toJson(),
    );
    final spawnResult = await result.future.timeout(
      const Duration(seconds: 6),
      onTimeout: () => const SessionIntentResult(
        id: 'probe-spawn-1',
        status: SessionIntentStatus.expired,
        code: 'probe_timeout',
      ),
    );
    stdout.writeln('spawn result: ${spawnResult.status.name}');
  }
```

- [ ] **Step 2: Verify it analyzes**

```bash
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings tool/session_protocol_probe.dart
```

Expected: no errors. (Manual desktop verification — run while the desktop App is on the current build — is a delivery-checklist item, not an automated test.)

- [ ] **Step 3: Commit**

```bash
git add client/tool/session_protocol_probe.dart
git commit -m "feat(session-protocol): add --spawn to the desktop probe"
```

---

### Task 7: Final verification

**Files:** none (verification only; commit only if a check requires a fix).

- [ ] **Step 1: Run the analyzer**

```bash
cd client && flutter analyze --no-fatal-infos --no-fatal-warnings
```

Expected: no errors. In particular, no "missing implementation of `spawnSession`" on any `SessionControlPort` implementer, and no unused-import warnings.

- [ ] **Step 2: Run all touched test files together**

```bash
cd client && dart run tool/run_tests.dart \
  test/services/session_protocol/session_capabilities_test.dart \
  test/services/session_protocol/session_spawn_request_test.dart \
  test/services/session_protocol/session_authority_test.dart \
  test/services/session_protocol/session_server_client_test.dart \
  test/services/session_sync/spawn_create_request_test.dart \
  test/services/chat/launch/session_tab_surface_coordinator_test.dart
```

Expected: PASS (routing matrix 5, spawn model 4, authority 16, server/client 4, builder 3, surface hidden 1 + existing).

- [ ] **Step 3: Run the full suite once (delivery gate)**

```bash
cd client && dart run tool/run_tests.dart
```

Expected: PASS. Adding `hidden`/`spawnRequest`/`spawnSession` must not change any existing assertion; if a test regressed, fix the test rather than reintroducing old behavior.

- [ ] **Step 4: Commit any fallout fixes**

```bash
git status --short
# Stage only files changed for fallout fixes, then:
git commit -m "test: align session-protocol tests with spawn plumbing"
```

If no files changed, skip this step.

- [ ] **Step 5: Manual desktop verification (checklist, no automated test)**

With the desktop App running the current build:

```bash
cd client && dart run tool/session_protocol_probe.dart --watch 3
# helloAck must print caps containing intent.session.spawn
cd client && dart run tool/session_protocol_probe.dart --spawn probe-s1 --workspace <a-real-workspaceId>
# expect: intentResult id=probe-spawn-1 status=applied, followed by a sessionList delta
```

---

## Self-Review

**Spec coverage (stage-1 slice):**

- A.2 capability 分级路由: Task 1 (`resolveSessionCreateRoute`, full matrix) + Task 5 (client saves `serverCaps`, computes `negotiatedCaps`).
- A.3 判定入口 / `originAuthority` / placeholder tab: intentionally deferred to the cutover plan (spec stage 5). Documented, not silently dropped.
- B.1 typed `session.spawn` + whitelist + `applied` (accepted) semantics: Tasks 2, 4, 5. Idempotency uses client-pre-generated `sessionId` (→ `fixedSessionId`) + existing `deadline` guard.
- B.2 `session.create` stays pure: unchanged — `session.spawn` is a distinct op with its own handler.
- B.3 `SessionControlPort` narrow extension: Task 4 adds only `spawnSession(SessionSpawnRequest)` (scalars/typed map); `sendPrompt`/`answerAsk` deferred.
- B.4 desktop headless creation entry: Task 3 (`hidden` tab) + Task 4 (`ChatSessionControlPort.spawnSession` → `buildDelegatedCreateRequest` → `requestCreateAndOpenSession`). Relies on the existing `onSessionCreated → publishSessionList` path for the row broadcast (no double publish).
- B.5 whitelist / add-only / no generic exec: `SessionSpawnRequest` drops unknown keys (`'exec'` test), no `SessionCreateRequest` passthrough.
- E testing: routing matrix, whitelist round-trip, authority spawn (applied/rejected/epoch/deadline/control_failed), caps capture, spawn round-trip, hidden-tab, pure builder; probe for independent desktop verification.

**Safety / cutover:** stage 1 advertises only `intent.session.spawn`; `resolveSessionCreateRoute` requires `intent.prompt.send` (+ `content.terminal.screen` for PTY), so production always self-creates. The decision is NOT wired into the creation action, so there is no inert delegate branch. Stages 2–5 grow the cap lists and wire the cutover.

**Placeholder scan:** no TBD/TODO; every step has exact code or an exact command with expected output. Deferred items are explicitly named with their owning plan, not left as stubs.

**Type consistency:** `SessionSpawnRequest` is the single payload type used by `SessionIntent.spawnRequest` (Task 2), `SessionClient.spawnSession` (Task 5), `SessionControlPort.spawnSession` (Task 4), `SessionAuthority` (Task 4), and `buildDelegatedCreateRequest` (Task 3). Both `_Control` fakes implement the identical `spawnSession` signature. `hidden` is `bool` on `SessionCreateRequest`/`SessionOpenRequest` and copied in `withSession`.

**Known coverage gap:** `ChatSessionControlPort.spawnSession` glue (workspace resolution + `_chat.requestCreateAndOpenSession`) is not unit-tested with a real `ChatCubit` fixture — it is exercised by the pure builder test (Task 3), `flutter analyze` (Task 7), and the probe (Task 6 / manual). The cutover plan should add a ChatCubit-backed integration test for the full desktop create + publish path.

**Known behavior change:** none. `SessionServer` now advertises one extra cap (`intent.session.spawn`) and the client declares it; older/newer peers simply ignore unknown caps. The `helloAck`/`hello` caps lists are otherwise identical for the four base caps.

## Handoff notes for the cutover plan (stages 2–5)

- **Wire the routing decision**: `SessionClientConnection.spawnSession` + `SessionProtocolController.spawnSession` (thin pass-throughs to `SessionClient.spawnSession`), then consult `resolveSessionCreateRoute(negotiatedCaps: ..., requiresTerminalScreen: ...)` at the creation-action entry (`requestCreateAndOpenSession` / `submitWorkspaceLandingMessage`). Keep the no-queue/no-replay rule for spawn (contrast with `createSession`'s `_pendingCreates`).
- **Grow the caps**: add `intent.prompt.send` (stage 2), `intent.ask.answer` (stage 3), `content.terminal.screen` (stage 4) to BOTH `defaultServerCapabilities` and `clientCapabilities` as each loop lands. This is the rollout switch; do not flip it early.
- **Extend the whitelist**: add team fields (`teamId`/`memberId`/seed flags) and first-prompt delivery (desktop `acp_runtime_attach.dart`) — `SessionSpawnRequest` is add-only. Remove the `StateError` guard in `buildDelegatedCreateRequest` when team reconstruction is implemented.
- **Placeholder tab + binding + `originAuthority`**: stage 1 creates no mobile-side placeholder; the row arrives via the desktop-published `session.list` delta. Add placeholder staging, out-of-order binding (with `session.refresh` fallback), spawn-failure fallback to local creation, and persist `originAuthority` in the cutover.
- **Publishing**: `session.spawn` deliberately does NOT call `authority.publishSessionList`; it relies on the desktop's `onSessionCreated → publishSessionList`. If the cutover introduces a creation path that does NOT fire `onSessionCreated`, revisit to avoid either a missing or a duplicated row.

---

Plan complete and saved to `docs/superpowers/plans/2026-11-12-desktop-authority-session-creation-phase-1.md`. Two execution options:

1. **Subagent-Driven (recommended)** — I dispatch a fresh subagent per task, review between tasks, fast iteration.
2. **Parallel Session (separate)** — Open a new session with executing-plans, batch execution with checkpoints.

Which approach?
