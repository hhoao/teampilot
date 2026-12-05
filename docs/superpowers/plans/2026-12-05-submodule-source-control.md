# Submodule Source Control Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show each changed Git submodule as its own selectable repository in the source-control panel, with real files, diffs, staging, and commits, while keeping the parent repository's gitlink behavior intact.

**Architecture:** The parent repository's `git status --porcelain=v2` already returns a changed submodule as a normal entry whose `<sub>` field starts with `S`. Parse that field into `GitFileChange`, derive the changed submodule roots from the parent status, and reuse `GitCubit`/`GitRepoStore` with the submodule directory as the repo root. The panel gains a second-level submodule chip row and switches its body to the submodule cubit.

**Tech Stack:** Flutter/Dart, `flutter_bloc` (`Cubit`, `BlocSelector`, `BlocListener`), existing `GitService` process runner, Slang l10n, `dart run tool/run_tests.dart`.

**Design doc:** `docs/superpowers/specs/2026-12-05-submodule-source-control-design.md`

## Global Constraints

- Never invoke `flutter test` directly. Use `cd client && dart run tool/run_tests.dart <paths/options>`.
- Fast inner loop is `cd client && flutter analyze`; verify each task with the focused test file(s).
- l10n is Slang-based. Add keys to `client/lib/i18n/git_en.i18n.json` and `client/lib/i18n/git_zh.i18n.json`, then run `cd client && dart run tool/generate_l10n.dart`. Do not edit generated `*.g.dart` files.
- Paths: use `AppPaths.pathContextForDataRoot(root)` for joining/normalizing repo-relative paths; never `Directory.current`.
- Diagnostics use `AppLogger`, never `print`.
- User-facing errors use `context.l10n`.
- Keep the existing `git status --porcelain=v2 --branch --untracked-files=all` invocation. Do not add a `git submodule` discovery command for the changed-submodule list.
- A submodule entry's `<sub>` field uses uppercase `C` (commit changed), `M` (tracked content changed), and `U` (untracked content). Ordinary entries use `N...`.
- Do not change `discardAll` semantics.
- Commit after every task.

---

## File Structure

- `client/lib/models/git_status.dart` — `GitFileChange` gains submodule classification fields.
- `client/lib/services/git/git_service.dart` — parse `<sub>`/mode into those fields; add `initSubmodule`.
- `client/lib/cubits/git_cubit.dart` — active-listener pinning; `initSubmodule` wrapper.
- `client/lib/services/git/git_repo_store.dart` — refresh changed submodule cubits; pin-aware LRU.
- `client/lib/widgets/git/git_source_control_panel.dart` — submodule selection state, chip row, body wiring, navigation/guards/banner.
- `client/lib/widgets/git/git_change_tile.dart` — submodule icon/tooltip; disable discard.
- `client/lib/widgets/git/git_context_menu.dart` — optional disabled/tooltip discard item.
- `client/lib/i18n/git_en.i18n.json`, `client/lib/i18n/git_zh.i18n.json` — new strings.
- Tests:
  - `client/test/services/git/git_service_test.dart`
  - `client/test/cubits/git_cubit_test.dart`
  - `client/test/services/git/git_repo_store_refresh_test.dart`
  - `client/test/widgets/git/git_source_control_panel_selection_test.dart`
  - `client/test/widgets/git/git_change_tile_test.dart`

---

### Task 1: Parse submodule entries from porcelain v2

**Files:**
- Modify: `client/lib/models/git_status.dart:12-50`
- Modify: `client/lib/services/git/git_service.dart:171-219`
- Test: `client/test/services/git/git_service_test.dart` (inside `group('GitService.status')`)

**Interfaces:**
- Produces: `GitFileChange.isSubmodule`, `GitFileChange.submoduleCommitChanged`, `GitFileChange.submoduleWorktreeDirty` (all `bool`, default `false`). Later tasks read these fields.

- [ ] **Step 1: Write the failing test**

Add this test inside `group('GitService.status')` in `client/test/services/git/git_service_test.dart`, after the existing first parsing test:

```dart
    test('marks gitlink entries as submodules with their sub state', () async {
      const statusOut =
          '# branch.oid abcdef\n'
          '# branch.head main\n'
          '1 .M S.M. 160000 160000 160000 h h client/packages/dirty\n'
          '1 .M SC.. 160000 160000 160000 h h client/packages/ahead\n'
          '1 .M S..U 160000 160000 160000 h h client/packages/untracked\n'
          '1 .M N... 100644 100644 100644 h h lib/plain.dart\n';
      final runner = _FakeRunner({
        _inRepo: _ok('true\n'),
        'status': _ok(statusOut),
      });
      final service = GitService(
        runner: LocalGitCommandRunner(runner: runner.call),
      );

      final status = await service.status('/repo');

      final dirty = status.unstaged.firstWhere(
        (c) => c.path == 'client/packages/dirty',
      );
      expect(dirty.isSubmodule, isTrue);
      expect(dirty.submoduleWorktreeDirty, isTrue);
      expect(dirty.submoduleCommitChanged, isFalse);

      final ahead = status.unstaged.firstWhere(
        (c) => c.path == 'client/packages/ahead',
      );
      expect(ahead.isSubmodule, isTrue);
      expect(ahead.submoduleCommitChanged, isTrue);
      expect(ahead.submoduleWorktreeDirty, isFalse);

      final untracked = status.unstaged.firstWhere(
        (c) => c.path == 'client/packages/untracked',
      );
      expect(untracked.isSubmodule, isTrue);
      expect(untracked.submoduleWorktreeDirty, isTrue);

      final plain = status.unstaged.firstWhere(
        (c) => c.path == 'lib/plain.dart',
      );
      expect(plain.isSubmodule, isFalse);
      expect(plain.submoduleCommitChanged, isFalse);
      expect(plain.submoduleWorktreeDirty, isFalse);
    });
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/git/git_service_test.dart`

Expected: FAIL — `isSubmodule` is not defined on `GitFileChange`.

- [ ] **Step 3: Add the fields to `GitFileChange`**

In `client/lib/models/git_status.dart`, replace the class body with:

```dart
class GitFileChange extends Equatable {
  const GitFileChange({
    required this.path,
    required this.kind,
    required this.staged,
    this.originalPath,
    this.isSubmodule = false,
    this.submoduleCommitChanged = false,
    this.submoduleWorktreeDirty = false,
  });

  /// Path relative to the repository root.
  final String path;

  /// Previous path when [kind] is [GitChangeKind.renamed]; otherwise null.
  final String? originalPath;

  final GitChangeKind kind;

  /// True when this entry comes from the index (staged) area.
  final bool staged;

  /// True when this entry is a Git submodule (gitlink).
  final bool isSubmodule;

  /// True when the submodule's checked-out commit differs from the recorded
  /// gitlink (porcelain v2 `<sub>` field `C`).
  final bool submoduleCommitChanged;

  /// True when the submodule has tracked or untracked content changes
  /// (porcelain v2 `<sub>` field `M` or `U`).
  final bool submoduleWorktreeDirty;

  GitFileChange copyWith({bool? staged, GitChangeKind? kind}) => GitFileChange(
    path: path,
    originalPath: originalPath,
    kind: kind ?? this.kind,
    staged: staged ?? this.staged,
    isSubmodule: isSubmodule,
    submoduleCommitChanged: submoduleCommitChanged,
    submoduleWorktreeDirty: submoduleWorktreeDirty,
  );

  /// Single-letter badge shown in the UI (M/A/D/R/U/?).
  String get badge => switch (kind) {
    GitChangeKind.modified => 'M',
    GitChangeKind.added => 'A',
    GitChangeKind.deleted => 'D',
    GitChangeKind.renamed => 'R',
    GitChangeKind.conflicted => 'U',
    GitChangeKind.untracked => '?',
  };

  @override
  List<Object?> get props => [
    path,
    kind,
    staged,
    originalPath,
    isSubmodule,
    submoduleCommitChanged,
    submoduleWorktreeDirty,
  ];
}
```

- [ ] **Step 4: Parse the `<sub>` field**

In `client/lib/services/git/git_service.dart`, replace `_parseTrackedEntry` with:

```dart
  static void _parseTrackedEntry(
    String line,
    String type,
    List<GitFileChange> staged,
    List<GitFileChange> unstaged,
  ) {
    final parts = line.split(' ');
    if (parts.length < 9) return;
    final xy = parts[1];
    final x = xy[0];
    final y = xy[1];

    final sub = parts[2];
    final mode = parts[3];
    final isSubmodule = sub.startsWith('S') || mode == '160000';
    final submoduleCommitChanged =
        isSubmodule && sub.length > 1 && sub[1] == 'C';
    final submoduleWorktreeDirty =
        isSubmodule &&
        ((sub.length > 2 && sub[2] == 'M') ||
            (sub.length > 3 && sub[3] == 'U'));

    String path;
    String? originalPath;
    if (type == '2') {
      // "2 <xy> <sub> <mH> <mI> <mW> <hH> <hI> <X><score> <path>\t<orig>"
      final tail = parts.sublist(9).join(' ');
      final tabIdx = tail.indexOf('\t');
      if (tabIdx >= 0) {
        path = tail.substring(0, tabIdx);
        originalPath = tail.substring(tabIdx + 1);
      } else {
        path = tail;
      }
    } else {
      path = parts.sublist(8).join(' ');
    }

    if (x != '.') {
      staged.add(
        GitFileChange(
          path: path,
          originalPath: originalPath,
          kind: _kindFromCode(x),
          staged: true,
          isSubmodule: isSubmodule,
          submoduleCommitChanged: submoduleCommitChanged,
          submoduleWorktreeDirty: submoduleWorktreeDirty,
        ),
      );
    }
    if (y != '.') {
      unstaged.add(
        GitFileChange(
          path: path,
          originalPath: originalPath,
          kind: _kindFromCode(y),
          staged: false,
          isSubmodule: isSubmodule,
          submoduleCommitChanged: submoduleCommitChanged,
          submoduleWorktreeDirty: submoduleWorktreeDirty,
        ),
      );
    }
  }
```

- [ ] **Step 5: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/services/git/git_service_test.dart`

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add client/lib/models/git_status.dart client/lib/services/git/git_service.dart client/test/services/git/git_service_test.dart
git commit -m "feat(git): parse submodule entries from porcelain v2"
```

---

### Task 2: Let `GitCubit` be pinned against LRU eviction

**Files:**
- Modify: `client/lib/cubits/git_cubit.dart:199-206` (insert after `minOperationVisible`)
- Test: `client/test/cubits/git_cubit_test.dart`

**Interfaces:**
- Produces: `bool GitCubit.hasActiveListeners`, `void GitCubit.addListener(void Function())`, `void GitCubit.removeListener(void Function())`. `GitRepoStore` and the panel use these to keep displayed cubits alive.

- [ ] **Step 1: Write the failing test**

Add this test inside `main()` in `client/test/cubits/git_cubit_test.dart`:

```dart
  test('tracks active listeners for LRU pinning', () {
    final cubit = GitCubit(
      service: _FakeGitService(
        statusToReturn: const GitRepoStatus(isRepository: true),
      ),
      registry: AgentCatalog.instance,
    );
    addTearDown(cubit.close);

    expect(cubit.hasActiveListeners, isFalse);
    void listener() {}
    cubit.addListener(listener);
    expect(cubit.hasActiveListeners, isTrue);
    cubit.removeListener(listener);
    expect(cubit.hasActiveListeners, isFalse);
  });
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/cubits/git_cubit_test.dart`

Expected: FAIL — `hasActiveListeners` is not defined.

- [ ] **Step 3: Add the listener registration**

In `client/lib/cubits/git_cubit.dart`, immediately after the `minOperationVisible` field declaration, add:

```dart
  /// Pinned while a source-control view or chip is displaying this cubit;
  /// [GitRepoStore] skips pinned cubits when evicting its LRU cache.
  bool get hasActiveListeners => _activeListeners.isNotEmpty;

  final Set<void Function()> _activeListeners = {};

  /// Registers a display owner (chip or body). The callback is only a token;
  /// state delivery continues through `BlocBuilder`/`BlocSelector`.
  void addListener(void Function() listener) => _activeListeners.add(listener);

  /// Unregisters a display owner.
  void removeListener(void Function() listener) =>
      _activeListeners.remove(listener);
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/cubits/git_cubit_test.dart`

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add client/lib/cubits/git_cubit.dart client/test/cubits/git_cubit_test.dart
git commit -m "feat(git): let GitCubit be pinned against LRU eviction"
```

---

### Task 3: Refresh changed submodules from the repo store

**Files:**
- Modify: `client/lib/services/git/git_repo_store.dart:157-187` (`refreshAll`)
- Modify: `client/lib/services/git/git_repo_store.dart:216-235` (`_evict`)
- Test: `client/test/services/git/git_repo_store_refresh_test.dart`

**Interfaces:**
- Consumes: `GitFileChange.isSubmodule` (Task 1), `GitCubit.hasActiveListeners` (Task 2).
- Produces: `refreshAll` refreshes changed submodule cubits and treats a selected submodule (an `activeRoot` outside `roots`) as a fast-path root.

- [ ] **Step 1: Write the failing tests**

Add these tests to `client/test/services/git/git_repo_store_refresh_test.dart` (add `import 'package:teampilot/models/git_status.dart';` at the top):

```dart
  test('refreshAll keeps changed submodule cubits warm', () {
    var now = DateTime(2026, 1, 1);
    final store = GitRepoStore(
      registry: AgentCatalog.instance,
      cubitFactory: (root, workContext) => _SpyGitCubit(),
      clock: () => now,
    );
    addTearDown(store.dispose);
    final context = testRuntimeContext('/home');

    final parent =
        store.cubitFor('/repo-a', workContext: context) as _SpyGitCubit;
    parent.debugSetState(
      const GitState(
        repoRoot: '/repo-a',
        status: GitRepoStatus(
          isRepository: true,
          unstaged: [
            GitFileChange(
              path: 'packages/sub',
              kind: GitChangeKind.modified,
              staged: false,
              isSubmodule: true,
            ),
          ],
        ),
      ),
    );
    final sub =
        store.cubitFor('/repo-a/packages/sub', workContext: context)
            as _SpyGitCubit;

    store.refreshAll(
      const ['/repo-a'],
      workContext: context,
      activeRoot: '/repo-a',
    );
    expect(parent.refreshCalls, 1);
    expect(sub.refreshCalls, 1);

    now = now.add(const Duration(seconds: 5));
    store.refreshAll(
      const ['/repo-a'],
      workContext: context,
      activeRoot: '/repo-a',
    );
    expect(parent.refreshCalls, 2);
    expect(
      sub.refreshCalls,
      1,
      reason: 'submodule refresh follows the background interval',
    );

    now = now.add(
      GitRepoStore.backgroundRefreshInterval + const Duration(seconds: 1),
    );
    store.refreshAll(
      const ['/repo-a'],
      workContext: context,
      activeRoot: '/repo-a',
    );
    expect(sub.refreshCalls, 2);
  });

  test('refreshAll fast-paths a selected submodule outside roots', () {
    var now = DateTime(2026, 1, 1);
    final store = GitRepoStore(
      registry: AgentCatalog.instance,
      cubitFactory: (root, workContext) => _SpyGitCubit(),
      clock: () => now,
    );
    addTearDown(store.dispose);
    final context = testRuntimeContext('/home');

    final sub =
        store.cubitFor('/repo-a/packages/sub', workContext: context)
            as _SpyGitCubit;

    store.refreshAll(
      const ['/repo-a'],
      workContext: context,
      activeRoot: '/repo-a/packages/sub',
    );
    expect(sub.refreshCalls, 1);

    now = now.add(const Duration(seconds: 5));
    store.refreshAll(
      const ['/repo-a'],
      workContext: context,
      activeRoot: '/repo-a/packages/sub',
    );
    expect(sub.refreshCalls, 2);
  });

  test('does not evict a pinned status cubit', () {
    final store = GitRepoStore(
      registry: AgentCatalog.instance,
      cubitFactory: (root, workContext) => _SpyGitCubit(),
      maxRetained: 2,
    );
    addTearDown(store.dispose);
    final context = testRuntimeContext('/home');

    final a =
        store.cubitFor('/repo-a', workContext: context) as _SpyGitCubit;
    void listener() {}
    a.addListener(listener);
    final b = store.cubitFor('/repo-b', workContext: context);
    store.cubitFor('/repo-c', workContext: context);

    expect(a.isClosed, isFalse);
    expect(b.isClosed, isTrue);
    a.removeListener(listener);
  });
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/git/git_repo_store_refresh_test.dart`

Expected: FAIL — submodule cubits are not refreshed and pinned cubits are evicted.

- [ ] **Step 3: Implement submodule refresh in `refreshAll`**

Replace `refreshAll` in `client/lib/services/git/git_repo_store.dart` with:

```dart
  void refreshAll(
    Iterable<String> roots, {
    required RuntimeContext workContext,
    String? activeRoot,
  }) {
    final nonEmpty = roots.where((r) => r.isNotEmpty).toList(growable: false);
    if (nonEmpty.isEmpty) return;
    final selected = activeRoot?.trim();
    final active = selected != null && nonEmpty.contains(selected)
        ? selected
        : nonEmpty.first;
    final key = workContext.target.id;
    final now = _now();
    final last = _lastBackgroundRefreshAt[key];
    final backgroundDue =
        last == null || now.difference(last) >= backgroundRefreshInterval;
    for (final root in nonEmpty) {
      final cubit = cubitFor(root, workContext: workContext);
      if (root == active || backgroundDue) {
        cubit.refresh();
      }
      for (final subRoot in _changedSubmoduleRoots(cubit)) {
        if (subRoot == selected) continue;
        if (backgroundDue) {
          cubitFor(subRoot, workContext: workContext).refresh();
        }
      }
    }
    if (selected != null &&
        selected.isNotEmpty &&
        !nonEmpty.contains(selected)) {
      cubitFor(selected, workContext: workContext).refresh();
    }
    if (backgroundDue) _lastBackgroundRefreshAt[key] = now;
  }

  /// Absolute roots of every changed submodule recorded in [parent]'s current
  /// status. `git status --porcelain=v2` already lists changed submodules, so
  /// this needs no extra discovery command.
  Iterable<String> _changedSubmoduleRoots(GitCubit parent) sync* {
    if (parent.isClosed) return;
    final root = parent.state.repoRoot;
    if (root.isEmpty) return;
    final pathContext = AppPaths.pathContextForDataRoot(root);
    final seen = <String>{};
    for (final change in [
      ...parent.state.status.staged,
      ...parent.state.status.unstaged,
    ]) {
      if (!change.isSubmodule) continue;
      final subRoot = pathContext.normalize(
        pathContext.join(root, change.path),
      );
      if (seen.add(subRoot)) yield subRoot;
    }
  }
```

- [ ] **Step 4: Make status-cubit eviction pin-aware**

Replace `_evict` in `client/lib/services/git/git_repo_store.dart` with:

```dart
  void _evict() {
    while (_cubits.length > _maxRetained) {
      final oldestKey = _oldestEvictableStatusKey();
      if (oldestKey == null) break;
      _cubits.remove(oldestKey)?.close();
    }
    while (_graphCubits.length > _maxRetained) {
      final oldestEvictable = _oldestEvictableGraphKey();
      // 全部图 cubit 都有监听者（面板挂载中）时暂停淘汰，避免关闭在用面板。
      if (oldestEvictable == null) break;
      _graphCubits.remove(oldestEvictable)?.close();
    }
  }

  /// LRU 序里第一个没有监听者的状态 cubit key；全被占用时返回 null。
  String? _oldestEvictableStatusKey() {
    for (final entry in _cubits.entries) {
      if (!entry.value.hasActiveListeners) return entry.key;
    }
    return null;
  }
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/services/git/git_repo_store_refresh_test.dart`

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add client/lib/services/git/git_repo_store.dart client/test/services/git/git_repo_store_refresh_test.dart
git commit -m "feat(git): refresh changed submodules from the repo store"
```

---

### Task 4: Add submodule source-control strings

**Files:**
- Modify: `client/lib/i18n/git_en.i18n.json`
- Modify: `client/lib/i18n/git_zh.i18n.json`
- Generated: `client/lib/l10n/*.g.dart` (via script)

**Interfaces:**
- Produces: `l10n.git.submodules`, `l10n.git.submoduleTooltip`, `l10n.git.submoduleUninitialized`, `l10n.git.submodulePointerChanged`, `l10n.git.discardSubmoduleHint`, `l10n.git.initializeSubmodule`, `l10n.git.initializingSubmodule`.

- [ ] **Step 1: Add English strings**

In `client/lib/i18n/git_en.i18n.json`, insert after `"discardSelected"`:

```json
  "discardSubmoduleHint": "Submodule changes must be discarded inside the submodule repository.",
```

Insert after `"stagedChanges"`:

```json
  "submodulePointerChanged": "This submodule has no local changes. Its pointer changed in the parent repository — commit it there.",
  "submodules": "Submodules",
  "submoduleTooltip": "Submodule — click to open its own repository",
  "submoduleUninitialized": "Submodule not initialized. Run git submodule update --init to check out its files.",
  "initializeSubmodule": "Initialize submodule",
  "initializingSubmodule": "Initializing submodule…",
```

- [ ] **Step 2: Add Chinese strings**

In `client/lib/i18n/git_zh.i18n.json`, insert after `"discardSelected"`:

```json
  "discardSubmoduleHint": "请在子模块仓库内丢弃子模块的改动。",
```

Insert after `"stagedChanges"`:

```json
  "submodulePointerChanged": "该子模块本地没有改动；父仓库中的子模块指针已变更，请回到父仓库提交。",
  "submodules": "子模块",
  "submoduleTooltip": "子模块——点击打开其独立仓库",
  "submoduleUninitialized": "子模块尚未初始化。运行 git submodule update --init 检出文件后即可查看改动。",
  "initializeSubmodule": "初始化子模块",
  "initializingSubmodule": "正在初始化子模块…",
```

- [ ] **Step 3: Regenerate l10n**

Run: `cd client && dart run tool/generate_l10n.dart`

Expected: exits 0 and updates the generated localization files.

- [ ] **Step 4: Analyze**

Run: `cd client && flutter analyze`

Expected: no errors from the new keys.

- [ ] **Step 5: Commit**

```bash
git add client/lib/i18n/git_en.i18n.json client/lib/i18n/git_zh.i18n.json client/lib/l10n
git commit -m "feat(git): add submodule source control strings"
```

---

### Task 5: Panel submodule selector and body switching

**Files:**
- Modify: `client/lib/widgets/git/git_source_control_panel.dart:63-168` (`_GitSourceControlPanelState`)
- Modify: `client/lib/widgets/git/git_source_control_panel.dart:170-297` (`_RepoSelector`/`_RepoChip`, add pin)
- Modify: `client/lib/widgets/git/git_source_control_panel.dart:299-317` (`_GitRepoBody` constructor)
- Test: `client/test/widgets/git/git_source_control_panel_selection_test.dart`

**Interfaces:**
- Consumes: `GitFileChange.isSubmodule` (Task 1), `GitCubit.addListener/removeListener` (Task 2), `refreshAll` submodule cadence (Task 3), l10n keys (Task 4).
- Produces: `_selectedSubmodule` state, `_SubmoduleSelector`, `_SubmoduleChip`, `_CubitPin`; `_GitRepoBody` fields `isSubmodule`, `parentRoot`, `submoduleRelativePath`, `parentPointerChanged`, `onOpenSubmodule`, `onInitializeSubmodule`.

- [ ] **Step 1: Write the failing widget tests**

In `client/test/widgets/git/git_source_control_panel_selection_test.dart`, add a configurable service factory and a submodule stub.

At the top of `main()`, add `late GitService Function() serviceFactory;` next to the existing `late` declarations. In `setUp`, replace `GitService.debugOverrideFactory = _EmptyGitStub.new;` with:

```dart
    serviceFactory = _EmptyGitStub.new;
    GitService.debugOverrideFactory = () => serviceFactory();
```

Add this stub class after `_EmptyGitStub`:

```dart
class _SubmoduleGitStub extends GitService {
  bool submoduleInitialized = false;
  bool pointerChanged = false;
  bool submoduleClean = false;
  final List<String> diffCalls = [];
  final List<String> discardCalls = [];

  @override
  Future<bool> get isAvailable async => true;

  @override
  Future<GitRepoStatus> status(String dir) async {
    if (dir == '/repo-a') {
      return GitRepoStatus(
        isRepository: true,
        branch: 'main',
        hasCommits: true,
        unstaged: [
          GitFileChange(
            path: 'packages/sub',
            kind: GitChangeKind.modified,
            staged: false,
            isSubmodule: true,
            submoduleCommitChanged: pointerChanged,
            submoduleWorktreeDirty: !pointerChanged,
          ),
        ],
      );
    }
    if (dir == '/repo-a/packages/sub') {
      if (!submoduleInitialized) {
        return const GitRepoStatus(isRepository: false, hasCommits: false);
      }
      if (submoduleClean) {
        return const GitRepoStatus(
          isRepository: true,
          branch: 'main',
          hasCommits: true,
        );
      }
      return const GitRepoStatus(
        isRepository: true,
        branch: 'main',
        hasCommits: true,
        unstaged: [
          GitFileChange(
            path: 'lib/file.dart',
            kind: GitChangeKind.modified,
            staged: false,
          ),
        ],
      );
    }
    return const GitRepoStatus(isRepository: false, hasCommits: false);
  }

  @override
  Future<String> diffAgainstHead(
    String dir,
    String relativePath, {
    bool ignoreWhitespace = false,
    bool fullContext = false,
    bool untracked = false,
  }) async {
    diffCalls.add('$dir:$relativePath');
    return 'diff -- $relativePath\n';
  }

  @override
  Future<void> discard(String dir, GitFileChange change) async {
    discardCalls.add(change.path);
  }
}
```

Add these tests at the end of `main()`:

```dart
  testWidgets('lists changed submodules and switches to the submodule repo', (
    tester,
  ) async {
    final stub = _SubmoduleGitStub()..submoduleInitialized = true;
    serviceFactory = () => stub;
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Submodules'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('git-submodule-chip:packages/sub')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('git-submodule-chip:packages/sub')),
    );
    await tester.pumpAndSettle();

    expect(find.text('file.dart'), findsOneWidget);
    expect(selectedRoot.value, '/repo-a/packages/sub');
  });

  testWidgets('selecting the parent root returns to the parent repository', (
    tester,
  ) async {
    final stub = _SubmoduleGitStub()..submoduleInitialized = true;
    serviceFactory = () => stub;
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a', '/repo-b'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('git-submodule-chip:packages/sub')),
    );
    await tester.pumpAndSettle();
    expect(selectedRoot.value, '/repo-a/packages/sub');

    await tester.tap(find.byTooltip('/repo-a'));
    await tester.pumpAndSettle();
    expect(selectedRoot.value, '/repo-a');
    expect(find.text('file.dart'), findsNothing);
  });

  testWidgets('hides the submodule row when no submodule changed', (
    tester,
  ) async {
    serviceFactory = _EmptyGitStub.new;
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Submodules'), findsNothing);
  });
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/widgets/git/git_source_control_panel_selection_test.dart`

Expected: FAIL — no `Submodules` label or chip.

- [ ] **Step 3: Replace the panel state and build**

In `client/lib/widgets/git/git_source_control_panel.dart`, replace the whole `_GitSourceControlPanelState` class (from `class _GitSourceControlPanelState` through its closing brace before `class _RepoSelector`) with:

```dart
class _GitSourceControlPanelState extends State<GitSourceControlPanel> {
  String? _selectedRoot;

  /// Relative path of the submodule shown inside [_activeRoot], or null for the
  /// workspace root itself.
  String? _selectedSubmodule;

  /// Lifecycle host 的选择上报通道；宿主缺席（如单测直挂面板）时为 null。
  RightToolsLifecycleData? _lifecycle;

  /// Non-empty workspace folders, primary first.
  List<String> get _roots =>
      widget.roots.where((p) => p.isNotEmpty).toList(growable: false);

  String get _activeRoot {
    final roots = _roots;
    if (roots.isEmpty) return '';
    final selected = _selectedRoot;
    if (selected != null && roots.contains(selected)) return selected;
    return roots.first;
  }

  GitRepoStore get _store => context.read<GitRepoStore>();

  RuntimeContext get _workContext => widget.workContext;

  GitCubit _cubitFor(String root) =>
      _store.cubitFor(root, workContext: _workContext);

  String _submoduleRoot(String parentRoot, String relativePath) {
    final pathContext = AppPaths.pathContextForDataRoot(parentRoot);
    return pathContext.normalize(pathContext.join(parentRoot, relativePath));
  }

  static List<String> _submodulePaths(GitRepoStatus status) {
    final seen = <String>{};
    final paths = <String>[];
    for (final change in [...status.staged, ...status.unstaged]) {
      if (change.isSubmodule && seen.add(change.path)) paths.add(change.path);
    }
    return paths;
  }

  static bool _parentPointerChanged(
    GitRepoStatus status,
    String submodulePath,
  ) {
    for (final change in [...status.staged, ...status.unstaged]) {
      if (change.isSubmodule && change.path == submodulePath) {
        return change.submoduleCommitChanged;
      }
    }
    return false;
  }

  void _reportRoot(String? submodule) {
    final active = _activeRoot;
    if (active.isEmpty) return;
    _lifecycle?.selectedGitRoot.value = submodule == null
        ? active
        : _submoduleRoot(active, submodule);
  }

  void _selectRoot(String root) {
    setState(() {
      _selectedRoot = root;
      _selectedSubmodule = null;
    });
    unawaited(_cubitFor(root).refresh(manual: true));
    _reportRoot(null);
  }

  void _selectSubmodule(String relativePath) {
    setState(() => _selectedSubmodule = relativePath);
    unawaited(
      _cubitFor(_submoduleRoot(_activeRoot, relativePath)).refresh(manual: true),
    );
    _reportRoot(relativePath);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _lifecycle = RightToolsLifecycle.maybeOf(context);
  }

  @override
  void didUpdateWidget(covariant GitSourceControlPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.roots != oldWidget.roots) {
      _selectedSubmodule = null;
      _reportRoot(null);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final active = _activeRoot;
      if (active.isNotEmpty) _cubitFor(active).refresh();
      _reportRoot(null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final roots = _roots;
    if (roots.isEmpty) {
      return _GitCenteredHint(
        icon: Icons.source_outlined,
        text: context.l10n.git.notARepository,
      );
    }
    final activeRoot = _activeRoot;
    final parentCubit = _cubitFor(activeRoot);
    return BlocProvider.value(
      value: parentCubit,
      child: BlocListener<GitCubit, GitState>(
        listenWhen: (prev, next) => prev.status != next.status,
        listener: (context, state) {
          final selected = _selectedSubmodule;
          if (selected == null) return;
          if (_submodulePaths(state.status).contains(selected)) return;
          setState(() => _selectedSubmodule = null);
          _reportRoot(null);
        },
        child: BlocSelector<GitCubit, GitState, List<String>>(
          selector: (state) => _submodulePaths(state.status),
          builder: (context, submodules) {
            final submodule = _selectedSubmodule != null &&
                    submodules.contains(_selectedSubmodule)
                ? _selectedSubmodule
                : null;
            final bodyCubit = submodule == null
                ? parentCubit
                : _cubitFor(_submoduleRoot(activeRoot, submodule));
            final body = _GitRepoBody(
              key: ValueKey('git-repo:$activeRoot:${submodule ?? ''}'),
              cubit: bodyCubit,
              workContext: _workContext,
              workspaceId: widget.workspaceId,
              treeIndentGuidesVisible: widget.treeIndentGuidesVisible,
              horizontalScrollEnabled: widget.horizontalScrollEnabled,
              isSubmodule: submodule != null,
              parentRoot: activeRoot,
              submoduleRelativePath: submodule,
              parentPointerChanged: submodule != null &&
                  _parentPointerChanged(parentCubit.state.status, submodule),
              onOpenSubmodule: _selectSubmodule,
              onInitializeSubmodule: null,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (roots.length > 1)
                  _RepoSelector(
                    cubitFor: _cubitFor,
                    roots: roots,
                    selected: activeRoot,
                    onSelect: _selectRoot,
                  ),
                if (submodules.isNotEmpty)
                  _SubmoduleSelector(
                    parentRoot: activeRoot,
                    paths: submodules,
                    selected: submodule,
                    cubitFor: (relativePath) =>
                        _cubitFor(_submoduleRoot(activeRoot, relativePath)),
                    onSelect: _selectSubmodule,
                  ),
                Expanded(child: body),
              ],
            );
          },
        ),
      ),
    );
  }
}
```

- [ ] **Step 4: Add the submodule selector and pin wrapper**

In the same file, after `_DirtyBadge` (before `_GitRepoBody`), add:

```dart
class _SubmoduleSelector extends StatelessWidget {
  const _SubmoduleSelector({
    required this.parentRoot,
    required this.paths,
    required this.selected,
    required this.cubitFor,
    required this.onSelect,
  });

  final String parentRoot;
  final List<String> paths;
  final String? selected;
  final GitCubit Function(String relativePath) cubitFor;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final pathContext = AppPaths.pathContextForDataRoot(parentRoot);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.git.submodules,
            style: TpTextStyles.of(context).xsColored(
              Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 6,
              children: [
                for (final path in paths)
                  _SubmoduleChip(
                    path: path,
                    name: pathContext.basename(path),
                    cubit: cubitFor(path),
                    selected: path == selected,
                    onTap: () => onSelect(path),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SubmoduleChip extends StatelessWidget {
  const _SubmoduleChip({
    required this.path,
    required this.name,
    required this.cubit,
    required this.selected,
    required this.onTap,
  });

  final String path;
  final String name;
  final GitCubit cubit;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return BlocProvider.value(
      value: cubit,
      child: _CubitPin(
        cubit: cubit,
        child: BlocSelector<GitCubit, GitState, int>(
          selector: (state) {
            final status = state.status;
            return status.isRepository
                ? status.staged.length + status.unstaged.length
                : 0;
          },
          builder: (context, count) {
            return Tooltip(
              key: ValueKey('git-submodule-chip:$path'),
              message: name,
              child: TpHover(
                onTap: onTap,
                borderRadius: BorderRadius.circular(8),
                backgroundColor: selected
                    ? cs.surfaceContainerHigh
                    : Colors.transparent,
                hoverColor: selected
                    ? cs.surfaceContainerHigh
                    : cs.onSurface.withValues(alpha: 0.05),
                border: Border.all(
                  color: selected
                      ? cs.outlineVariant.withValues(alpha: 0.7)
                      : cs.outlineVariant.withValues(alpha: 0.5),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.account_tree_outlined,
                      size: 14,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        name,
                        overflow: TextOverflow.ellipsis,
                        style: TpTextStyles.of(context).smColored(
                          selected ? cs.onSurface : cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (count > 0)
                      _DirtyBadge(count: count, selected: selected)
                    else
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: cs.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Pins [cubit] while [child] is mounted so [GitRepoStore] cannot evict it.
class _CubitPin extends StatefulWidget {
  const _CubitPin({required this.cubit, required this.child});

  final GitCubit cubit;
  final Widget child;

  @override
  State<_CubitPin> createState() => _CubitPinState();
}

class _CubitPinState extends State<_CubitPin> {
  void _listener() {}

  @override
  void initState() {
    super.initState();
    widget.cubit.addListener(_listener);
  }

  @override
  void didUpdateWidget(covariant _CubitPin oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cubit != widget.cubit) {
      oldWidget.cubit.removeListener(_listener);
      widget.cubit.addListener(_listener);
    }
  }

  @override
  void dispose() {
    widget.cubit.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
```

- [ ] **Step 5: Pin the root chips**

In `_RepoChip.build`, change the opening `return BlocProvider.value(` to:

```dart
    return _CubitPin(
      cubit: cubit,
      child: BlocProvider.value(
```

Then add one extra closing `),` before the `);` that ends the `build` method, so the existing `BlocProvider.value(...)` becomes the `child` of `_CubitPin`. Do not change the existing selector or builder.

- [ ] **Step 6: Extend `_GitRepoBody` with the new fields**

In `_GitRepoBody`'s constructor, add:

```dart
    this.isSubmodule = false,
    this.parentRoot,
    this.submoduleRelativePath,
    this.parentPointerChanged = false,
    this.onOpenSubmodule,
    this.onInitializeSubmodule,
```

and the fields:

```dart
  final bool isSubmodule;
  final String? parentRoot;
  final String? submoduleRelativePath;
  final bool parentPointerChanged;
  final ValueChanged<String>? onOpenSubmodule;
  final Future<void> Function()? onInitializeSubmodule;
```

- [ ] **Step 7: Pin the body cubit**

In `_GitRepoBodyState`, add a no-op pin listener and register/unregister it:

```dart
  void _pinListener() {}

  @override
  void initState() {
    super.initState();
    _cubit.addListener(_pinListener);
    _commitController.text = _cubit.state.commitMessage;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _changesListReady = true);
    });
  }

  @override
  void didUpdateWidget(covariant _GitRepoBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cubit != widget.cubit) {
      oldWidget.cubit.removeListener(_pinListener);
      widget.cubit.addListener(_pinListener);
    }
  }

  @override
  void dispose() {
    _cubit.removeListener(_pinListener);
    _commitController.dispose();
    _changesScrollController.dispose();
    super.dispose();
  }
```

- [ ] **Step 8: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/widgets/git/git_source_control_panel_selection_test.dart`

Expected: PASS.

- [ ] **Step 9: Analyze**

Run: `cd client && flutter analyze`

Expected: no errors.

- [ ] **Step 10: Commit**

```bash
git add client/lib/widgets/git/git_source_control_panel.dart client/test/widgets/git/git_source_control_panel_selection_test.dart
git commit -m "feat(git): add submodule selector to the source control panel"
```

---

### Task 6: Navigate from a submodule row, guard discard, show hints

**Files:**
- Modify: `client/lib/widgets/git/git_source_control_panel.dart:346-420` (`_openDiff`, `_openFile`, `_confirmDiscard`)
- Modify: `client/lib/widgets/git/git_source_control_panel.dart:574-604` (`_buildShell` non-repo branch)
- Modify: `client/lib/widgets/git/git_source_control_panel.dart` (add banner widget)
- Test: `client/test/widgets/git/git_source_control_panel_selection_test.dart`

**Interfaces:**
- Consumes: `_GitRepoBody` fields from Task 5.
- Produces: submodule row navigation, discard guard, uninitialized hint, pointer banner.

- [ ] **Step 1: Write the failing widget tests**

Add these tests at the end of `main()` in `client/test/widgets/git/git_source_control_panel_selection_test.dart`:

```dart
  testWidgets('tapping a submodule row opens its repository instead of a diff', (
    tester,
  ) async {
    final stub = _SubmoduleGitStub()..submoduleInitialized = true;
    serviceFactory = () => stub;
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('changes:file:packages/sub')),
    );
    await tester.pumpAndSettle();

    expect(selectedRoot.value, '/repo-a/packages/sub');
    expect(stub.diffCalls, isEmpty);
    expect(find.text('file.dart'), findsOneWidget);
  });

  testWidgets('shows the uninitialized hint for an uninitialized submodule', (
    tester,
  ) async {
    final stub = _SubmoduleGitStub();
    serviceFactory = () => stub;
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('git-submodule-chip:packages/sub')),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Submodule not initialized'), findsOneWidget);
    expect(find.text('Create Git repository'), findsNothing);
  });

  testWidgets('shows a pointer banner for a clean submodule', (tester) async {
    final stub = _SubmoduleGitStub()
      ..submoduleInitialized = true
      ..pointerChanged = true
      ..submoduleClean = true;
    serviceFactory = () => stub;
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('git-submodule-chip:packages/sub')),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('pointer changed in the parent repository'),
      findsOneWidget,
    );
  });
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/widgets/git/git_source_control_panel_selection_test.dart`

Expected: FAIL — tapping the row opens a diff / no hint / no banner.

- [ ] **Step 3: Redirect submodule rows to the submodule repository**

In `_GitRepoBodyState._openDiff`, insert this guard as the first statement, before the existing diff code:

```dart
    if (change.isSubmodule) {
      widget.onOpenSubmodule?.call(change.path);
      return;
    }
```

In `_openFile`, insert the same guard as the first statement:

```dart
    if (change.isSubmodule) {
      widget.onOpenSubmodule?.call(change.path);
      return;
    }
```

- [ ] **Step 4: Guard discard**

In `_confirmDiscard`, insert this guard as the first statement, before the confirmation dialog:

```dart
    if (change.isSubmodule) {
      AppToast.show(
        context,
        message: context.l10n.git.discardSubmoduleHint,
        variant: TpToastVariant.error,
      );
      return;
    }
```

- [ ] **Step 5: Replace the generic not-a-repository view for submodules**

In `_buildShell`, replace the `if (!state.isRepository)` block with:

```dart
    if (!state.isRepository) {
      if (state.isLoading) {
        return const Center(child: CircularProgressIndicator());
      }
      if (widget.isSubmodule) {
        return _GitCenteredHint(
          icon: Icons.account_tree_outlined,
          text: l10n.git.submoduleUninitialized,
          action: widget.onInitializeSubmodule == null
              ? null
              : TextButton.icon(
                  onPressed: _initializingSubmodule
                      ? null
                      : () async {
                          setState(() => _initializingSubmodule = true);
                          try {
                            await widget.onInitializeSubmodule!();
                          } finally {
                            if (mounted) {
                              setState(() => _initializingSubmodule = false);
                            }
                          }
                        },
                  icon: _initializingSubmodule
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_outlined),
                  label: Text(l10n.git.initializeSubmodule),
                ),
        );
      }
      return _GitCenteredHint(
        icon: Icons.source_outlined,
        text: l10n.git.notARepository,
        action: TextButton.icon(
          onPressed: state.busy
              ? null
              : () => unawaited(_cubit.initializeRepository()),
          icon: state.operation == GitOperation.init
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.create_new_folder_outlined),
          label: Text(l10n.git.initializeRepository),
        ),
      );
    }
```

Add `var _initializingSubmodule = false;` to `_GitRepoBodyState`.

- [ ] **Step 6: Add the pointer banner**

In `_buildShell`, insert this block between the commit-box `BlocSelector`'s trailing `const SizedBox(height: 12),` and the `Expanded(` that contains the changes tree:

```dart
          if (widget.isSubmodule && widget.parentPointerChanged)
            BlocSelector<GitCubit, GitState, bool>(
              selector: (state) => !state.status.hasChanges,
              builder: (context, noChanges) => noChanges
                  ? Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _GitBanner(
                        icon: Icons.info_outline,
                        text: l10n.git.submodulePointerChanged,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
```

Add this widget near `_GitCenteredHint`:

```dart
class _GitBanner extends StatelessWidget {
  const _GitBanner({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: cs.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TpTextStyles.of(
                context,
              ).xsColored(cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}
```

- [ ] **Step 7: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/widgets/git/git_source_control_panel_selection_test.dart`

Expected: PASS.

- [ ] **Step 8: Analyze**

Run: `cd client && flutter analyze`

Expected: no errors.

- [ ] **Step 9: Commit**

```bash
git add client/lib/widgets/git/git_source_control_panel.dart client/test/widgets/git/git_source_control_panel_selection_test.dart
git commit -m "feat(git): navigate submodule rows and guard submodule discard"
```

---

### Task 7: Submodule icon, tooltip, and disabled discard in the row menu

**Files:**
- Modify: `client/lib/widgets/git/git_change_tile.dart:66-92` (leading icon)
- Modify: `client/lib/widgets/git/git_change_tile.dart:158-170` (context menu call)
- Modify: `client/lib/widgets/git/git_context_menu.dart:9-51`
- Test: `client/test/widgets/git/git_change_tile_test.dart`

**Interfaces:**
- Consumes: `GitFileChange.isSubmodule` (Task 1), l10n keys (Task 4).
- Produces: submodule rows render a repository icon; the context-menu Discard item is disabled for submodules.

- [ ] **Step 1: Write the failing tests**

Add these tests to `client/test/widgets/git/git_change_tile_test.dart` (before the closing brace of `main()`):

```dart
  testWidgets('submodule change renders a submodule icon', (tester) async {
    await runOnDesktop(tester, () async {
      await tester.pumpWidget(
        wrap(
          tile(
            change: const GitFileChange(
              path: 'packages/sub',
              kind: GitChangeKind.modified,
              staged: false,
              isSubmodule: true,
            ),
          ),
        ),
      );
      expect(find.byIcon(Icons.account_tree_outlined), findsOneWidget);
    });
  });

  testWidgets('submodule context menu disables discard', (tester) async {
    var discardCalls = 0;
    await runOnDesktop(tester, () async {
      await tester.pumpWidget(
        wrap(
          tile(
            change: const GitFileChange(
              path: 'packages/sub',
              kind: GitChangeKind.modified,
              staged: false,
              isSubmodule: true,
            ),
            onDiscard: () => discardCalls++,
          ),
        ),
      );
      final center = tester.getCenter(find.byType(GitChangeTile));
      final gesture = await tester.startGesture(
        center,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Discard changes'));
      await tester.pump();
      expect(discardCalls, 0);
    });
  });
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/widgets/git/git_change_tile_test.dart`

Expected: FAIL — no submodule icon; Discard dispatches.

- [ ] **Step 3: Render the submodule icon**

In `client/lib/widgets/git/git_change_tile.dart`, add the l10n import:

```dart
import '../../l10n/l10n_extensions.dart';
```

Replace the `FileIconWidget(fileName: name)` entry in the `leading` list with:

```dart
      if (change.isSubmodule)
        Tooltip(
          message: context.l10n.git.submoduleTooltip,
          child: Icon(
            Icons.account_tree_outlined,
            size: 16,
            color: cs.onSurfaceVariant,
          ),
        )
      else
        FileIconWidget(fileName: name),
```

- [ ] **Step 4: Pass the discard state to the context menu**

In the `GitFileContextMenu.show` call inside `GitChangeTile.build`, add:

```dart
              discardEnabled: !change.isSubmodule,
              discardTooltip: change.isSubmodule
                  ? context.l10n.git.discardSubmoduleHint
                  : null,
```

- [ ] **Step 5: Add the context-menu parameters**

In `client/lib/widgets/git/git_context_menu.dart`, add parameters to `show`:

```dart
    bool discardEnabled = true,
    String? discardTooltip,
```

and update the discard item:

```dart
      TpActionMenuSpec.item(
        value: 'discard',
        icon: Icons.undo,
        label: l10n.git.discard,
        destructive: true,
        enabled: discardEnabled,
        tooltip: discardTooltip,
      ),
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/widgets/git/git_change_tile_test.dart`

Expected: PASS.

- [ ] **Step 7: Analyze**

Run: `cd client && flutter analyze`

Expected: no errors.

- [ ] **Step 8: Commit**

```bash
git add client/lib/widgets/git/git_change_tile.dart client/lib/widgets/git/git_context_menu.dart client/test/widgets/git/git_change_tile_test.dart
git commit -m "feat(git): mark submodule rows and disable submodule discard"
```

---

### Task 8: Initialize an uninitialized submodule

**Files:**
- Modify: `client/lib/services/git/git_service.dart` (add `initSubmodule` near `init`)
- Modify: `client/lib/cubits/git_cubit.dart` (add `initSubmodule` near `initializeRepository`)
- Modify: `client/lib/widgets/git/git_source_control_panel.dart` (wire `onInitializeSubmodule`)
- Test: `client/test/services/git/git_service_test.dart`, `client/test/cubits/git_cubit_test.dart`, `client/test/widgets/git/git_source_control_panel_selection_test.dart`

**Interfaces:**
- Consumes: `_GitRepoBody.onInitializeSubmodule` (Task 6).
- Produces: `GitService.initSubmodule(String dir, String relativePath)`, `GitCubit.initSubmodule(String relativePath) -> Future<bool>`.

- [ ] **Step 1: Write the failing tests**

Add to `group('GitService mutations')` in `client/test/services/git/git_service_test.dart`:

```dart
    test('initSubmodule issues the expected argv', () async {
      final runner = _FakeRunner({});
      final service = GitService(
        runner: LocalGitCommandRunner(runner: runner.call),
      );

      await service.initSubmodule('/repo', 'packages/sub');

      expect(runner.calls, [
        ['submodule', 'update', '--init', '--', 'packages/sub'],
      ]);
    });
```

Add to `client/test/cubits/git_cubit_test.dart`:

```dart
  test('initSubmodule runs on the current root and refreshes', () async {
    final service = _FakeGitService(
      statusToReturn: const GitRepoStatus(isRepository: true),
    );
    final cubit = GitCubit(
      service: service,
      registry: AgentCatalog.instance,
      minOperationVisible: Duration.zero,
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    service.calls.clear();

    final ok = await cubit.initSubmodule('packages/sub');

    expect(ok, isTrue);
    expect(service.initSubmoduleCalls, ['/repo:packages/sub']);
    expect(service.calls, contains('status'));
  });
```

Add to `_FakeGitService` in `client/test/cubits/git_cubit_test.dart`:

```dart
  final List<String> initSubmoduleCalls = [];

  @override
  Future<void> initSubmodule(String dir, String relativePath) async {
    initSubmoduleCalls.add('$dir:$relativePath');
  }
```

Add the override to `_SubmoduleGitStub` in `client/test/widgets/git/git_source_control_panel_selection_test.dart`:

```dart
  final List<String> initSubmoduleCalls = [];

  @override
  Future<void> initSubmodule(String dir, String relativePath) async {
    initSubmoduleCalls.add('$dir:$relativePath');
    submoduleInitialized = true;
  }
```

Add to `client/test/widgets/git/git_source_control_panel_selection_test.dart`:

```dart
  testWidgets('initializes an uninitialized submodule', (tester) async {
    final stub = _SubmoduleGitStub();
    serviceFactory = () => stub;
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('git-submodule-chip:packages/sub')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Initialize submodule'));
    await tester.pumpAndSettle();

    expect(stub.initSubmoduleCalls, ['/repo-a:packages/sub']);
    expect(find.text('file.dart'), findsOneWidget);
  });
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/git/git_service_test.dart test/cubits/git_cubit_test.dart test/widgets/git/git_source_control_panel_selection_test.dart`

Expected: FAIL — `initSubmodule` is not defined.

- [ ] **Step 3: Add the service command**

In `client/lib/services/git/git_service.dart`, immediately after `init`:

```dart
  /// Checks out the submodule at [relativePath] inside [dir].
  Future<void> initSubmodule(String dir, String relativePath) =>
      _run(dir, ['submodule', 'update', '--init', '--', relativePath]);
```

- [ ] **Step 4: Add the cubit wrapper**

In `client/lib/cubits/git_cubit.dart`, immediately after `initializeRepository`:

```dart
  /// Initializes the submodule at [relativePath] in the current root, then
  /// refreshes the parent status.
  Future<bool> initSubmodule(String relativePath) => _mutate(
    GitOperation.init,
    () => _service.initSubmodule(state.repoRoot, relativePath),
  );
```

- [ ] **Step 5: Wire the panel callback**

In `_GitSourceControlPanelState.build`, replace:

```dart
              onInitializeSubmodule: null,
```

with:

```dart
              onInitializeSubmodule: submodule == null
                  ? null
                  : () async {
                      final ok = await parentCubit.initSubmodule(submodule);
                      if (!ok) return;
                      await _cubitFor(
                        _submoduleRoot(activeRoot, submodule),
                      ).refresh(manual: true);
                    },
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/services/git/git_service_test.dart test/cubits/git_cubit_test.dart test/widgets/git/git_source_control_panel_selection_test.dart`

Expected: PASS.

- [ ] **Step 7: Analyze**

Run: `cd client && flutter analyze`

Expected: no errors.

- [ ] **Step 8: Commit**

```bash
git add client/lib/services/git/git_service.dart client/lib/cubits/git_cubit.dart client/lib/widgets/git/git_source_control_panel.dart client/test/services/git/git_service_test.dart client/test/cubits/git_cubit_test.dart client/test/widgets/git/git_source_control_panel_selection_test.dart
git commit -m "feat(git): initialize submodules from the source control panel"
```

---

### Task 9: Final verification

**Files:**
- No new files.

- [ ] **Step 1: Run static analysis**

Run: `cd client && flutter analyze`

Expected: no errors or warnings introduced by this change.

- [ ] **Step 2: Run the focused test set**

Run:

```bash
cd client && dart run tool/run_tests.dart \
  test/services/git/git_service_test.dart \
  test/cubits/git_cubit_test.dart \
  test/services/git/git_repo_store_refresh_test.dart \
  test/widgets/git/git_source_control_panel_selection_test.dart \
  test/widgets/git/git_change_tile_test.dart \
  test/services/git/git_changes_visible_rows_test.dart
```

Expected: PASS.

- [ ] **Step 3: Run the full suite before delivery**

Run in the background:

```bash
cd client && dart run tool/run_tests.dart
```

Expected: PASS. This is the once-per-delivery full run required by `AGENTS.md`; do not run it for intermediate edits.

- [ ] **Step 4: Report**

Summarize:
- The changed-submodule chip row and body switching.
- The row navigation, discard guard, uninitialized hint, pointer banner, and init action.
- The refresh cadence and pin-aware LRU behavior.
- The exact test commands and results.
