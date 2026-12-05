# Landing Auto-Worktree Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** On the new-conversation page, choosing 「自动创建工作树」 arms that send; clicking send opens the chat immediately, creates a `wt-` branch worktree from the main worktree HEAD, then starts the task only after creation succeeds.

**Architecture:** A persisted flag on the landing draft arms the send. A pure planner names the branch and path. Both landing submitters open the session and paint the user bubble first, then call one shared function that runs `git worktree add` and publishes a session-scoped status row. Connect and team-generation kickoff run only when that function returns proceed.

**Tech Stack:** Flutter, bloc `ChatCubit` / `WorktreeCubit`, slang i18n, existing `GitWorktreeService` and `WorkspaceLayout.worktreePathFor`.

## Global Constraints

- Menu item and armed chip copy: 自动创建工作树 / Auto-create worktree (`workspace.chatLandingAutoCreateWorktree`).
- In-progress row: 正在创建 worktree / Creating worktree. Success title: 已创建 worktree / Worktree created. Next row, only while the session pod phase `isLaunching`: 正在启动任务 / Starting task.
- Failure keeps the title 正在创建 worktree, puts the git error in the expanded body, and does not show 正在启动任务 or connect.
- Branch name comes from one call to `randomWorktreeBranchName`. `git worktree add` runs once: `--no-track -b <branch> <path> <mainHead>`. No detached HEAD. No retry with a new name.
- Path is `WorkspaceLayout.worktreePathFor` → `<teampilotRoot>/worktrees/<repo>/<branch>`.
- Base commit is the first `git worktree list` entry's `head` (`GitWorktree.isMainWorktree`). Empty head is a failed row, not a landing-page block.
- Existing landing launch gates stay on the landing page, before `onSubmit`.
- Ask AI (`showLocationHeader: false`) and the sidebar create dialog do not gain this item.
- Rows are in-memory on `ChatState`, keyed by sessionId. `clearPendingLandingPrompt` must not remove a finished create row. Do not persist the log into history.
- Git stdout and stderr are captured when the process exits. No streaming requirement. Spinner is the in-progress indicator.
- Stop before add succeeds must not connect, even if add later exits 0. Do not `git worktree remove`.
- l10n: edit `client/lib/i18n/workspace_en.i18n.json` and `workspace_zh.i18n.json` only, then `cd client && dart run tool/generate_l10n.dart`. Do not hand-edit `translations*.g.dart`.

---

### Task 1: Persist the arming flag

**Files:**
- Modify: `client/lib/models/landing_launch_context.dart`
- Modify: `client/lib/services/home_workspace/landing_prefs_store.dart`
- Modify: `client/lib/utils/workspace/landing_draft_resolver.dart` (`resolveLandingDraft` around line 137, `persistLandingDraft` around line 158)
- Test: `client/test/models/landing_launch_context_test.dart`
- Test: `client/test/services/home_workspace/workspace_launch_prefs_store_test.dart`

**Interfaces:**
- Consumes: nothing new
- Produces: `LandingLaunchContext.autoCreateWorktree` (`bool`, default `false`); `LandingLaunchContext.copyWith({bool? autoCreateWorktree})`; `LandingPrefs.autoCreateWorktree` with the same default. JSON key `autoCreateWorktree`, omitted when `false`.

- [ ] **Step 1: Write the failing tests**

Append to `client/test/models/landing_launch_context_test.dart`:

```dart
test('autoCreateWorktree defaults false and copyWith preserves it', () {
  const draft = LandingLaunchContext(isPersonal: true);
  expect(draft.autoCreateWorktree, isFalse);
  final armed = draft.copyWith(autoCreateWorktree: true);
  expect(armed.autoCreateWorktree, isTrue);
  expect(armed.copyWith().autoCreateWorktree, isTrue);
  expect(armed.copyWith(autoCreateWorktree: false).autoCreateWorktree, isFalse);
});
```

Append to `client/test/services/home_workspace/workspace_launch_prefs_store_test.dart`:

```dart
test('autoCreateWorktree round-trips and defaults false when the key is absent', () async {
  final fs = InMemoryFilesystem();
  final store = LandingPrefsStore(
    fs: fs,
    pathOverride: '/prefs.json',
    storage: fakeHomeStorage(filesystem: fs),
  );
  await store.save(
    'ws-a',
    const LandingPrefs(isPersonal: true, autoCreateWorktree: true),
  );
  expect((await store.prefsFor('ws-a'))?.autoCreateWorktree, isTrue);

  await store.save('ws-b', const LandingPrefs(isPersonal: true));
  expect((await store.prefsFor('ws-b'))?.autoCreateWorktree, isFalse);
});
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `cd client && flutter test test/models/landing_launch_context_test.dart test/services/home_workspace/workspace_launch_prefs_store_test.dart`

Expected: compile failure, `autoCreateWorktree` is not a constructor parameter.

- [ ] **Step 3: Add the field**

In `LandingLaunchContext`, add `this.autoCreateWorktree = false` to the constructor and `final bool autoCreateWorktree`. Thread it through `copyWith`, `==`, and `hashCode` the same way as `acp`.

In `LandingPrefs`, add `this.autoCreateWorktree = false` and `final bool autoCreateWorktree`. In `toJson`, add `if (autoCreateWorktree) 'autoCreateWorktree': true`. In `LandingPrefsStore._loadAll`, pass `autoCreateWorktree: m['autoCreateWorktree'] as bool? ?? false`.

In `resolveLandingDraft`, pass `autoCreateWorktree: prefs.autoCreateWorktree`. In `persistLandingDraft`, pass `autoCreateWorktree: draft.autoCreateWorktree` on the `LandingPrefs` it builds.

- [ ] **Step 4: Re-run the tests**

Run: `cd client && flutter test test/models/landing_launch_context_test.dart test/services/home_workspace/workspace_launch_prefs_store_test.dart`

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add client/lib/models/landing_launch_context.dart \
  client/lib/services/home_workspace/landing_prefs_store.dart \
  client/lib/utils/workspace/landing_draft_resolver.dart \
  client/test/models/landing_launch_context_test.dart \
  client/test/services/home_workspace/workspace_launch_prefs_store_test.dart
git commit -m "feat: persist landing auto-create worktree flag"
```

---

### Task 2: Arm the worktree menu without calling git

**Files:**
- Modify: `client/lib/i18n/workspace_en.i18n.json`
- Modify: `client/lib/i18n/workspace_zh.i18n.json`
- Create: `client/lib/pages/home_workspace/workspace/landing_auto_worktree.dart`
- Modify: `client/lib/pages/home_workspace/workspace/unbound_compose_body.dart` (`_applyDraft` ~819, `_selectProject` ~902, `_selectWorktree` ~931, `_currentDraft` ~993, header ~2015)
- Test: `client/test/pages/home_workspace/workspace/landing_auto_worktree_menu_test.dart`

**Interfaces:**
- Consumes: `LandingLaunchContext.autoCreateWorktree` from Task 1
- Produces: `const kLandingAutoCreateWorktree = 'landing-auto-create-worktree'`. Header menu prepends one `TpActionMenuSpec.item` with that value when `showsWorktreeSelector` is true. Selecting it sets the compose flag and does not call `WorktreeCubit.setCurrentWorktree`.

- [ ] **Step 1: Write the failing widget test**

Create `client/test/pages/home_workspace/workspace/landing_auto_worktree_menu_test.dart`. Test the helper that builds the spec list:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/pages/home_workspace/workspace/landing_auto_worktree.dart';

void main() {
  test('auto-create spec is first and selected only when armed', () {
    final specs = landingAutoWorktreeMenuSpecs(
      armed: true,
      autoCreateLabel: '自动创建工作树',
      worktreeSpecs: [
        TpActionMenuSpec.item(
          value: '/repo',
          icon: Icons.account_tree_outlined,
          label: 'main',
          selected: true,
        ),
      ],
    );
    expect(specs.first.value, kLandingAutoCreateWorktree);
    expect(specs.first.label, '自动创建工作树');
    expect(specs.first.selected, isTrue);
    expect(specs[1].selected, isFalse);
  });

  test('unarmed menu still leads with the item and leaves the path selected', () {
    final specs = landingAutoWorktreeMenuSpecs(
      armed: false,
      autoCreateLabel: '自动创建工作树',
      worktreeSpecs: [
        TpActionMenuSpec.item(
          value: '/repo',
          icon: Icons.account_tree_outlined,
          label: 'main',
          selected: true,
        ),
      ],
    );
    expect(specs.first.selected, isFalse);
    expect(specs[1].selected, isTrue);
  });
}
```

- [ ] **Step 2: Run the test and confirm it fails**

Run: `cd client && flutter test test/pages/home_workspace/workspace/landing_auto_worktree_menu_test.dart`

Expected: FAIL, `landing_auto_worktree.dart` does not exist.

- [ ] **Step 3: Implement the helper, copy, and compose wiring**

Add to both workspace i18n files, next to `chatLandingSelectWorktree`:

English: `"chatLandingAutoCreateWorktree": "Auto-create worktree"`

Chinese: `"chatLandingAutoCreateWorktree": "自动创建工作树"`

Regenerate: `cd client && dart run tool/generate_l10n.dart`

Create `client/lib/pages/home_workspace/workspace/landing_auto_worktree.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:shared_ui/shared_ui.dart';

const String kLandingAutoCreateWorktree = 'landing-auto-create-worktree';

List<TpActionMenuSpec> landingAutoWorktreeMenuSpecs({
  required bool armed,
  required String autoCreateLabel,
  required List<TpActionMenuSpec> worktreeSpecs,
}) {
  return [
    TpActionMenuSpec.item(
      value: kLandingAutoCreateWorktree,
      icon: Icons.account_tree_outlined,
      label: autoCreateLabel,
      selected: armed,
    ),
    for (final spec in worktreeSpecs)
      spec.isDivider
          ? spec
          : TpActionMenuSpec.item(
              value: spec.value,
              icon: spec.icon,
              label: spec.label ?? '',
              selected: armed ? false : spec.selected,
            ),
  ];
}
```

`TpActionMenuSpec` has no `copyWith`. The loop above rebuilds each item. `label` is `String?` on the spec (`tp_action_menu.dart`).

In `_UnboundComposeBodyState`, add `bool _autoCreateWorktree = false;`.

`_applyDraft`: `_autoCreateWorktree = draft.autoCreateWorktree;`

`_selectProject`, inside the `setState` that clears `_selectedWorktreePath`: also `_autoCreateWorktree = false;`

`_selectWorktree`: if `value == kLandingAutoCreateWorktree`, `setState(() => _autoCreateWorktree = true)`, `_persistDraft()`, return. Do not normalize it and do not call `setCurrentWorktree`. Any other value sets `_autoCreateWorktree = false` in the existing `setState`.

`_currentDraft`'s `LandingLaunchContext(...)`: add `autoCreateWorktree: _autoCreateWorktree`. Keep `workingDirectoryPath` as the resolved real worktree path even while armed, so a failed send still has a directory to fall back to.

Header `WorkspaceLandingHeaderRow` in `build`: when `worktreeResolver.showsWorktreeSelector`, pass

```dart
worktreeLabel: _autoCreateWorktree
    ? l10n.workspace.chatLandingAutoCreateWorktree
    : worktreeLabel,
worktreeMenuSpecs: landingAutoWorktreeMenuSpecs(
  armed: _autoCreateWorktree,
  autoCreateLabel: l10n.workspace.chatLandingAutoCreateWorktree,
  worktreeSpecs: worktreeResolver.menuSpecs(
    _autoCreateWorktree ? '' : selectedWorktreePath,
  ),
),
```

When the selector is hidden, keep today's `worktreeMenuSpecs` (do not prepend). Ask AI never builds this header (`showLocationHeader` is false).

- [ ] **Step 4: Re-run the test**

Run: `cd client && flutter test test/pages/home_workspace/workspace/landing_auto_worktree_menu_test.dart`

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add client/lib/i18n/workspace_en.i18n.json client/lib/i18n/workspace_zh.i18n.json \
  client/lib/l10n/translations.g.dart client/lib/l10n/translations_en.g.dart \
  client/lib/l10n/translations_zh.g.dart \
  client/lib/pages/home_workspace/workspace/landing_auto_worktree.dart \
  client/lib/pages/home_workspace/workspace/unbound_compose_body.dart \
  client/test/pages/home_workspace/workspace/landing_auto_worktree_menu_test.dart
git commit -m "feat: arm auto-create worktree from the landing menu"
```

---

### Task 3: Plan the branch and capture git output

**Files:**
- Create: `client/lib/services/git/auto_worktree_plan.dart`
- Modify: `client/lib/services/git/git_worktree_service.dart` (add `addLogged` beside `add`, do not change `add`)
- Test: `client/test/services/git/auto_worktree_plan_test.dart`
- Test: `client/test/services/git/git_worktree_service_test.dart` (create if absent; otherwise append)

**Interfaces:**
- Consumes: `randomWorktreeBranchName`, `GitWorktree.head`, `GitCommandRunner.runInDirectory`
- Produces:

```dart
class AutoWorktreePlan {
  const AutoWorktreePlan({
    required this.mainRepoPath,
    required this.baseOid,
    required this.branch,
    required this.worktreePath,
  });
  final String mainRepoPath;
  final String baseOid;
  final String branch;
  final String worktreePath;
}

AutoWorktreePlan? planAutoWorktree({
  required List<GitWorktree> worktrees,
  required String repoName,
  required String Function({required String repoName, required String branch}) layout,
  math.Random? random,
});

class WorktreeAddLog {
  const WorktreeAddLog({required this.ok, required this.log});
  final bool ok;
  final String log;
}

Future<WorktreeAddLog> addLogged(
  String repoPath,
  String worktreePath, {
  required String branch,
  String? baseRef,
});
```

`planAutoWorktree` returns null when `worktrees` is empty or the first entry's `head` is empty. `mainRepoPath` is `worktrees.first.path`. `branch` is `randomWorktreeBranchName([for (final w in worktrees) w.path], random: random)`. `worktreePath` is `layout(repoName: repoName, branch: branch)`.

- [ ] **Step 1: Write the failing tests**

`client/test/services/git/auto_worktree_plan_test.dart`:

```dart
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/git_worktree.dart';
import 'package:teampilot/services/git/auto_worktree_plan.dart';

void main() {
  GitWorktree wt(String path, String head, {String branch = 'refs/heads/main'}) {
    return GitWorktree(
      path: path,
      branch: branch,
      head: head,
      isBare: false,
      isMainWorktree: path == '/repo',
    );
  }

  test('plans wt- branch from the main worktree HEAD', () {
    final plan = planAutoWorktree(
      worktrees: [
        wt('/repo', 'abcdef1234567890'),
        wt('/wt/feature', '1111111111111111', branch: 'refs/heads/feature'),
      ],
      repoName: 'teampilot',
      layout: ({required String repoName, required String branch}) =>
          '/tp/worktrees/$repoName/$branch',
      random: Random(1),
    );
    expect(plan, isNotNull);
    expect(plan!.mainRepoPath, '/repo');
    expect(plan.baseOid, 'abcdef1234567890');
    expect(plan.branch, startsWith('wt-'));
    expect(plan.branch, hasLength(9));
    expect(plan.worktreePath, '/tp/worktrees/teampilot/${plan.branch}');
  });

  test('returns null without a HEAD', () {
    expect(
      planAutoWorktree(
        worktrees: [wt('/repo', '')],
        repoName: 'teampilot',
        layout: ({required String repoName, required String branch}) => branch,
      ),
      isNull,
    );
  });
}
```

For `addLogged`, look at an existing `GitWorktreeService` test or the `GitCommandRunner` fake used by worktree tests. If none exists, add `client/test/services/git/git_worktree_add_logged_test.dart` with a `GitCommandRunner` fake whose `runInDirectory` returns `GitCommandResult(exitCode: 0, stdout: 'out', stderr: 'Preparing worktree')` for args containing `worktree`, `add`, `--no-track`, `-b`. Assert `log` contains both `Preparing worktree` and `out`, and `ok` is true. A second case with `exitCode: 128` and `stderr: 'fatal: ...'` asserts `ok` is false and `log` contains `fatal`.

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `cd client && flutter test test/services/git/auto_worktree_plan_test.dart test/services/git/git_worktree_add_logged_test.dart`

Expected: FAIL, missing library / missing `addLogged`.

- [ ] **Step 3: Implement**

`auto_worktree_plan.dart` as specified above. Import `dart:math` and `worktree_branch_options.dart`.

`addLogged` calls `_runner.runInDirectory` directly (not `_run`, which drops success stderr). If `!await _runner.isAvailable`, return `WorktreeAddLog(ok: false, log: 'git executable not found on PATH')`. Args match `add` for a new branch: `['worktree', 'add', '--no-track', '-b', branch, worktreePath]` plus `baseRef` when non-empty. Log is stderr then stdout, joined by `\n`, skipping empty sides. `ok` is `exitCode == 0`. Leave `add` unchanged so the sidebar dialog stays the same.

- [ ] **Step 4: Re-run the tests**

Run: `cd client && flutter test test/services/git/auto_worktree_plan_test.dart test/services/git/git_worktree_add_logged_test.dart`

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add client/lib/services/git/auto_worktree_plan.dart \
  client/lib/services/git/git_worktree_service.dart \
  client/test/services/git/auto_worktree_plan_test.dart \
  client/test/services/git/git_worktree_add_logged_test.dart
git commit -m "feat: plan auto worktree branch and capture git add output"
```

---

### Task 4: Session status for the two rows

**Files:**
- Create: `client/lib/models/worktree_launch_status.dart`
- Modify: `client/lib/cubits/chat_state.dart`
- Modify: `client/lib/cubits/chat_cubit.dart` (next to `beginPendingLandingPrompt`, ~881)
- Test: `client/test/cubits/chat_cubit_pending_landing_prompt_test.dart`

**Interfaces:**
- Consumes: nothing from later tasks
- Produces:

```dart
enum WorktreeLaunchPhase { creating, created, failed }

class WorktreeLaunchStatus {
  const WorktreeLaunchStatus({required this.phase, this.log = ''});
  final WorktreeLaunchPhase phase;
  final String log;
}
```

`ChatState.worktreeLaunches` is `Map<String, WorktreeLaunchStatus>`, default `const {}`. Include it in `copyWith` and `props`.

```dart
void beginWorktreeLaunch(String sessionId);
void completeWorktreeLaunch(String sessionId, {required String log});
void failWorktreeLaunch(String sessionId, {required String log});
```

Empty session ids are no-ops. `clearPendingLandingPrompt` does not change `worktreeLaunches`.

- [ ] **Step 1: Write the failing test**

Append to `chat_cubit_pending_landing_prompt_test.dart`:

```dart
test('worktree launch status survives clearing the pending prompt', () {
  cubit.beginWorktreeLaunch('s1');
  expect(
    cubit.state.worktreeLaunches['s1']?.phase,
    WorktreeLaunchPhase.creating,
  );
  cubit.beginPendingLandingPrompt(sessionId: 's1', text: 'hello');
  cubit.completeWorktreeLaunch('s1', log: 'HEAD is now at abc');
  cubit.clearPendingLandingPrompt('s1');
  expect(cubit.state.pendingLandingPrompts, isEmpty);
  expect(cubit.state.worktreeLaunches['s1']?.phase, WorktreeLaunchPhase.created);
  expect(cubit.state.worktreeLaunches['s1']?.log, 'HEAD is now at abc');

  cubit.failWorktreeLaunch('s1', log: 'fatal');
  expect(cubit.state.worktreeLaunches['s1']?.phase, WorktreeLaunchPhase.failed);
  expect(cubit.state.worktreeLaunches['s1']?.log, 'fatal');
});
```

Import `worktree_launch_status.dart` if the phase enum is not exported from `chat_cubit.dart`. Export it from `chat_state.dart` via the model import so the test can import `chat_cubit.dart` only if `chat_cubit.dart` exports the model. Simplest: the test imports `package:teampilot/models/worktree_launch_status.dart`.

- [ ] **Step 2: Run the test and confirm it fails**

Run: `cd client && flutter test test/cubits/chat_cubit_pending_landing_prompt_test.dart`

Expected: FAIL, `beginWorktreeLaunch` is not defined.

- [ ] **Step 3: Implement the state and methods**

Add the model file. Add the map to `ChatState` following `pendingLandingPrompts` (constructor, field, `copyWith`, `props`).

Cubit methods emit a copied map. `begin` sets phase `creating` and log `''`. `complete` sets `created`. `fail` sets `failed`. Ignore blank session ids. Do not edit `clearPendingLandingPrompt`.

- [ ] **Step 4: Re-run the test**

Run: `cd client && flutter test test/cubits/chat_cubit_pending_landing_prompt_test.dart`

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add client/lib/models/worktree_launch_status.dart \
  client/lib/cubits/chat_state.dart client/lib/cubits/chat_cubit.dart \
  client/test/cubits/chat_cubit_pending_landing_prompt_test.dart
git commit -m "feat: keep auto worktree launch status on the chat session"
```

---

### Task 5: Render the create row and the starting row

**Files:**
- Modify: `client/lib/i18n/workspace_en.i18n.json`
- Modify: `client/lib/i18n/workspace_zh.i18n.json`
- Create: `client/lib/pages/chat/worktree_launch_rows.dart`
- Modify: `client/lib/pages/chat/session_history_thread.dart` (constructor, and the `SelectionArea` child around line 1383)
- Modify: `client/lib/pages/chat/session_history_review_messages.dart` (pass the new widget through)
- Modify: `client/lib/pages/chat/session_chat_message_area.dart` (read `worktreeLaunches[sid]` and `podFor(sid)?.phase.isLaunching` next to `pendingUserText`, ~332)
- Test: `client/test/pages/chat/worktree_launch_rows_test.dart`

**Interfaces:**
- Consumes: `WorktreeLaunchStatus` from Task 4; `SessionPhase.isLaunching`
- Produces: `WorktreeLaunchRows` widget. `SessionHistoryThread.worktreeLaunch` optional widget, placed in the scroll view under the message list.

Copy keys:

| key | zh | en |
| --- | --- | --- |
| `chatLandingCreatingWorktree` | 正在创建 worktree | Creating worktree |
| `chatLandingWorktreeCreated` | 已创建 worktree | Worktree created |
| `chatLandingStartingTask` | 正在启动任务 | Starting task |

- [ ] **Step 1: Write the failing widget test**

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/worktree_launch_status.dart';
import 'package:teampilot/pages/chat/worktree_launch_rows.dart';

Widget _host(Widget child) => MaterialApp(
  localizationsDelegates: appLocalizationsDelegates,
  supportedLocales: appLocalizationsSupportedLocales,
  locale: const Locale('zh'),
  home: Scaffold(body: child),
);

void main() {
  testWidgets('creating row is collapsed and expands to the log', (tester) async {
    await tester.pumpWidget(
      _host(
        const WorktreeLaunchRows(
          status: WorktreeLaunchStatus(
            phase: WorktreeLaunchPhase.creating,
            log: 'Preparing worktree',
          ),
          taskLaunching: false,
        ),
      ),
    );
    expect(find.text('正在创建 worktree'), findsOneWidget);
    expect(find.text('Preparing worktree'), findsNothing);
    await tester.tap(find.text('正在创建 worktree'));
    await tester.pump();
    expect(find.text('Preparing worktree'), findsOneWidget);
    expect(find.text('正在启动任务'), findsNothing);
  });

  testWidgets('created row renames and starting row follows while launching', (tester) async {
    await tester.pumpWidget(
      _host(
        const WorktreeLaunchRows(
          status: WorktreeLaunchStatus(
            phase: WorktreeLaunchPhase.created,
            log: 'done',
          ),
          taskLaunching: true,
        ),
      ),
    );
    expect(find.text('已创建 worktree'), findsOneWidget);
    expect(find.text('正在启动任务'), findsOneWidget);
  });

  testWidgets('failure keeps the creating title and hides the starting row', (tester) async {
    await tester.pumpWidget(
      _host(
        const WorktreeLaunchRows(
          status: WorktreeLaunchStatus(
            phase: WorktreeLaunchPhase.failed,
            log: 'fatal: boom',
          ),
          taskLaunching: true,
        ),
      ),
    );
    expect(find.text('正在创建 worktree'), findsOneWidget);
    expect(find.text('已创建 worktree'), findsNothing);
    expect(find.text('正在启动任务'), findsNothing);
  });
}
```

`appLocalizationsDelegates` and `appLocalizationsSupportedLocales` come from `package:teampilot/l10n/app_localizations.dart`, the same pair `client/test/pages/vault/vault_entry_detail_test.dart` uses.

- [ ] **Step 2: Run the test and confirm it fails**

Run: `cd client && flutter test test/pages/chat/worktree_launch_rows_test.dart`

Expected: FAIL, widget missing. Also run `cd client && dart run tool/generate_l10n.dart` after adding keys, before the implementation compiles.

- [ ] **Step 3: Implement the widget and place it under the thread**

`WorktreeLaunchRows` is a `StatefulWidget`. Local `bool _expanded`. Column of one or two rows.

Create row title: `failed` and `creating` use `chatLandingCreatingWorktree`. `created` uses `chatLandingWorktreeCreated`. Leading spinner (`CircularProgressIndicator`, small) only when `phase == creating`. Trailing `Icons.chevron_right`. Tap toggles `_expanded`. Expanded body is a `Text` of `status.log` when log is non-empty; otherwise an empty box. Default collapsed.

Starting row renders only when `status.phase == created && taskLaunching`. It is not expandable. Spinner plus `chatLandingStartingTask` plus a chevron with no tap.

In `session_chat_message_area.dart`, beside `pendingUserText`, select:

```dart
final worktreeLaunch = seatSelect<ChatCubit, WorktreeLaunchStatus?>(
  context,
  (c) => c.state.worktreeLaunches[sid],
);
final taskLaunching = sessionConnecting; // already computed from pod phase isLaunching
```

Pass `worktreeLaunch: worktreeLaunch == null ? null : WorktreeLaunchRows(status: worktreeLaunch, taskLaunching: taskLaunching)` into `SessionHistoryReviewMessages`, then into `SessionHistoryThread`.

In `session_history_thread.dart`, add `final Widget? worktreeLaunch`. Where `SelectionArea`'s child is `VirtualThreadViewport(...)`, wrap it:

```dart
child: Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    VirtualThreadViewport( /* existing args */ ),
    if (widget.worktreeLaunch != null) widget.worktreeLaunch!,
  ],
),
```

`VirtualThreadViewport.build` already returns a shrink-wrapped `Column`, so this stays inside the existing `SingleChildScrollView` under the user bubble. Do not add a footer API to `ai_message_ui`.

- [ ] **Step 4: Re-run the widget test**

Run: `cd client && flutter test test/pages/chat/worktree_launch_rows_test.dart`

Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add client/lib/i18n/workspace_en.i18n.json client/lib/i18n/workspace_zh.i18n.json \
  client/lib/l10n/translations.g.dart client/lib/l10n/translations_en.g.dart \
  client/lib/l10n/translations_zh.g.dart \
  client/lib/pages/chat/worktree_launch_rows.dart \
  client/lib/pages/chat/session_history_thread.dart \
  client/lib/pages/chat/session_history_review_messages.dart \
  client/lib/pages/chat/session_chat_message_area.dart \
  client/test/pages/chat/worktree_launch_rows_test.dart
git commit -m "feat: show worktree create and task start rows in chat"
```

---

### Task 6: Create the worktree after the chat opens and before launch

**Files:**
- Create: `client/lib/services/git/auto_worktree_launch.dart`
- Modify: `client/lib/pages/home_workspace/workspace/workspace_chat_pane.dart` (`_submit`, ~107)
- Modify: `client/lib/pages/home_workspace/workspace/workspace_session_actions.dart` (`submitWorkspaceLandingMessage`, after `beginPendingLandingPrompt` ~608, before connect ~630)
- Modify: `client/lib/pages/home_workspace/workspace/workspace_landing_generation_submit.dart`
- Modify: `client/lib/services/chat/team_generation/team_generation_coordinator.dart` (`start`, after `select`, before `waitForInputReady` ~217)
- Test: `client/test/services/git/auto_worktree_launch_test.dart`
- Test: `client/test/services/chat/team_generation/team_generation_coordinator_test.dart`

**Interfaces:**
- Consumes: `AutoWorktreePlan`, `WorktreeAddLog`, `GitWorktreeService.addLogged`, `ChatCubit.beginWorktreeLaunch` / `completeWorktreeLaunch` / `failWorktreeLaunch`, `kLandingAutoCreateWorktree` is not used here
- Produces:

```dart
class AutoWorktreeLaunchResult {
  const AutoWorktreeLaunchResult({required this.proceed, this.workingDirectory});
  final bool proceed;
  final String? workingDirectory;
}

Future<AutoWorktreeLaunchResult> runAutoWorktreeBeforeLaunch({
  required bool enabled,
  required AutoWorktreePlan? plan,
  required String? fallbackDirectory,
  required Future<WorktreeAddLog> Function(AutoWorktreePlan plan) add,
  required void Function(WorktreeLaunchPhase phase, String log) onStatus,
  required bool Function() cancelled,
  Future<void> Function()? onCreated,
});
```

When `enabled` is false, return `proceed: true` and `workingDirectory: fallbackDirectory` without calling `add`. When `enabled` and `plan` is null, `onStatus(failed, '')` and `proceed: false` (caller supplies the visible error text if log is empty, using `context.l10n.worktree.createFailed(error: 'missing main worktree HEAD')` before calling `failWorktreeLaunch`). When add returns `ok: false`, `onStatus(failed, log.log)` and `proceed: false`. When `cancelled()` is true before add, or becomes true after add, return `proceed: false` and do not call `onCreated`. On success, `onStatus(created, log.log)`, await `onCreated`, return `proceed: true` and `workingDirectory: plan.worktreePath`.

`TeamGenerationCoordinator.start` gains `Future<bool> Function(String builderSessionId)? beforeRuntime`. It is invoked after `select` and before `waitForInputReady`. `false` returns the `TeamGenerationStartResult` immediately and does not call `waitForInputReady` or `deliverTracked`. `null` keeps today's behavior.

- [ ] **Step 1: Write the failing tests**

`client/test/services/git/auto_worktree_launch_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/worktree_launch_status.dart';
import 'package:teampilot/services/git/auto_worktree_launch.dart';
import 'package:teampilot/services/git/auto_worktree_plan.dart';
import 'package:teampilot/services/git/git_worktree_service.dart';

void main() {
  const plan = AutoWorktreePlan(
    mainRepoPath: '/repo',
    baseOid: 'abc',
    branch: 'wt-abcdef',
    worktreePath: '/tp/worktrees/teampilot/wt-abcdef',
  );

  test('failure does not proceed and reports the git log', () async {
    final phases = <WorktreeLaunchPhase>[];
    final result = await runAutoWorktreeBeforeLaunch(
      enabled: true,
      plan: plan,
      fallbackDirectory: '/repo',
      add: (_) async => const WorktreeAddLog(ok: false, log: 'fatal'),
      onStatus: (phase, log) {
        phases.add(phase);
        if (phase == WorktreeLaunchPhase.failed) expect(log, 'fatal');
      },
      cancelled: () => false,
    );
    expect(result.proceed, isFalse);
    expect(phases, [WorktreeLaunchPhase.creating, WorktreeLaunchPhase.failed]);
  });

  test('stop after a successful add does not proceed', () async {
    var calls = 0;
    final result = await runAutoWorktreeBeforeLaunch(
      enabled: true,
      plan: plan,
      fallbackDirectory: '/repo',
      add: (_) async {
        calls++;
        return const WorktreeAddLog(ok: true, log: 'created');
      },
      onStatus: (_, _) {},
      cancelled: () => calls > 0,
    );
    expect(result.proceed, isFalse);
  });

  test('success proceeds with the planned directory', () async {
    var created = false;
    final result = await runAutoWorktreeBeforeLaunch(
      enabled: true,
      plan: plan,
      fallbackDirectory: '/repo',
      add: (p) async {
        expect(p.branch, 'wt-abcdef');
        return const WorktreeAddLog(ok: true, log: 'ok');
      },
      onStatus: (phase, _) {
        if (phase == WorktreeLaunchPhase.created) created = true;
      },
      cancelled: () => false,
    );
    expect(created, isTrue);
    expect(result.proceed, isTrue);
    expect(result.workingDirectory, plan.worktreePath);
  });
}
```

`onStatus(creating, '')` runs before `add`. The failure test asserts `log == 'fatal'` only for the failed phase.

In `team_generation_coordinator_test.dart`, add a test that constructs the coordinator the same way as the existing start test (`events[0]` is `builderCreated`). Pass `beforeRuntime: (_) async => false`. Assert the returned builder id is non-empty, `port.events` contains a `select:` entry, and `port.events` has no `deliverTracked:` entry.

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `cd client && flutter test test/services/git/auto_worktree_launch_test.dart test/services/chat/team_generation/team_generation_coordinator_test.dart`

Expected: launch test fails to compile. Coordinator test fails because `start` has no `beforeRuntime`.

- [ ] **Step 3: Implement the gate and both call sites**

Write `auto_worktree_launch.dart` to the contract above. Publish `creating` immediately before `await add(plan)`.

`WorkspaceChatPane._submit`:

- Resolve `workingDirectory` exactly as today when `draft.autoCreateWorktree` is false.
- When true, read `WorktreeCubit` (catch `ProviderNotFoundException` and treat worktrees as empty). `repoName` is the basename of `draft.projectFolderPath` or `workspace.firstFolderPath` (same split as `workspace_sidebar.dart` `_basename`). `layout` is `WorkspaceLayout(teampilotRoot: storage.paths.basePath, fs: storage.fs).worktreePathFor`. `autoPlan = planAutoWorktree(...)`.
- Persist the draft with `copyWith(autoCreateWorktree: false)` before the submit call, leaving `workingDirectoryPath` unchanged. On `delivered == true` and `autoPlan != null`, persist again with `workingDirectoryPath: autoPlan.worktreePath`.
- Pass `autoPlan` into both `submitWorkspaceLandingGeneration` and `widget.submitter`. Extend `WorkspaceLandingMessageSubmitter` and `submitWorkspaceLandingGeneration` with `AutoWorktreePlan? autoWorktree`.

`submitWorkspaceLandingMessage`:

- Capture `ChatCubit`, and `WorktreeCubit?` / `GitWorktreeService?` before any await that can unmount the landing. Service comes from `GitWorktreeService.forContext` on the workspace tools context. If tools are missing, `add` returns `WorktreeAddLog(ok: false, log: 'git executable not found on PATH')`.
- Session create uses `autoWorktree?.worktreePath ?? workingDirectory`. A missing directory is allowed at create time. Do not point the CLI at the main checkout when a plan exists.
- After `beginPendingLandingPrompt`, if `autoWorktree != null ||` the caller passed a bool `autoCreateWorktree` that is true:

```dart
final gate = await runAutoWorktreeBeforeLaunch(
  enabled: true,
  plan: autoWorktree,
  fallbackDirectory: workingDirectory,
  add: (plan) => git.addLogged(
    plan.mainRepoPath,
    plan.worktreePath,
    branch: plan.branch,
    baseRef: plan.baseOid,
  ),
  onStatus: (phase, log) {
    switch (phase) {
      case WorktreeLaunchPhase.creating:
        chatCubit.beginWorktreeLaunch(session.sessionId);
      case WorktreeLaunchPhase.created:
        chatCubit.completeWorktreeLaunch(session.sessionId, log: log);
      case WorktreeLaunchPhase.failed:
        chatCubit.failWorktreeLaunch(
          session.sessionId,
          log: log.isEmpty ? 'missing main worktree HEAD' : log,
        );
    }
  },
  cancelled: cancelled,
  onCreated: worktreeCubit == null
      ? null
      : () async {
          await worktreeCubit.load(autoWorktree!.mainRepoPath, force: true);
          worktreeCubit.setCurrentWorktree(autoWorktree.worktreePath);
        },
);
if (!gate.proceed) return false;
```

This block sits inside the existing `withCancellableOperatorDelivery` callback, before `_ensureLandingSessionConnected`. `cancelled` is that callback's predicate. When the flag is off, do not call the gate.

`submitWorkspaceLandingGeneration` passes `beforeRuntime` only when `autoWorktree != null` or a new `bool autoCreate` argument is true. The callback paints nothing itself if the builder session is already selected; it calls `chatCubit.beginPendingLandingPrompt(sessionId: builderSessionId, text: trimmed)` first, then `runAutoWorktreeBeforeLaunch`, and returns `gate.proceed`.

`TeamGenerationCoordinator.start` inserts:

```dart
if (beforeRuntime != null) {
  final proceed = await beforeRuntime(builderSessionId);
  if (!proceed) {
    return TeamGenerationStartResult(
      workflowId: workflowId,
      builderSessionId: builderSessionId,
    );
  }
}
```

immediately before `waitForInputReady`. Pass the planned path as `workingDirectoryPath` into `start` so `createBuilder` records it. `createBuilder` may stage the tab; `waitForInputReady` is the runtime gate and must stay after `beforeRuntime`. If a runtime test shows `createBuilder` already spawns the CLI, defer that spawn until after `beforeRuntime`. Do not move `git worktree add` back onto the landing page.

- [ ] **Step 4: Re-run the tests**

Run: `cd client && flutter test test/services/git/auto_worktree_launch_test.dart test/services/chat/team_generation/team_generation_coordinator_test.dart test/pages/home_workspace/workspace/workspace_session_actions_test.dart`

Expected: PASS. Fix call-site signature breaks in `workspace_session_actions_test.dart` by passing `autoWorktree: null` only if the parameter is required. Prefer an optional named parameter with default `null` so existing callers stay source-compatible.

- [ ] **Step 5: Commit**

```bash
git add client/lib/services/git/auto_worktree_launch.dart \
  client/lib/pages/home_workspace/workspace/workspace_chat_pane.dart \
  client/lib/pages/home_workspace/workspace/workspace_session_actions.dart \
  client/lib/pages/home_workspace/workspace/workspace_landing_generation_submit.dart \
  client/lib/services/chat/team_generation/team_generation_coordinator.dart \
  client/test/services/git/auto_worktree_launch_test.dart \
  client/test/services/chat/team_generation/team_generation_coordinator_test.dart
git commit -m "feat: create the landing worktree before the task starts"
```

---

## Spec coverage

- Menu arming, chip copy, cancel by picking a real worktree, hide on non-git: Task 2.
- Gates stay on the landing page: Task 6 does not move them; they already return before `onSubmit`.
- Open chat, paint the bubble, then git, then launch: Task 6 call order.
- Row copy and failure hiding the start row: Task 5.
- Branch, path, main HEAD, single add: Task 3 and Task 6 `addLogged` args.
- Draft cleared on send, success updates the path, failure does not: Task 6 pane persist.
- Generation shares the gate: Task 6 `beforeRuntime`.
- Stop: Task 6 `cancelled` test.
- Sidebar dialog and Ask AI unchanged: no tasks touch them.

## Self-review notes

- `TpActionMenuSpec` may not expose `copyWith`. Task 2 says to rebuild items with `selected: false` rather than invent `copyWith`.
- `runAutoWorktreeBeforeLaunch` publishes `creating` before `add`, then `failed` or `created`. The failure test must not require the creating log to equal `fatal`.
- Session create receives the planned path before the directory exists. Connect stays behind the gate.
