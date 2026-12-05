# Source Control: Show Submodule Changes as Separate Repositories

## Problem

The source control panel (`GitSourceControlPanel`) treats each workspace folder as
one Git repository. When a repository has Git submodules, `git status` reports a
submodule change as a single gitlink entry (for example
`1 .M S..U 160000 ... client/packages/shared_ui`), but:

- The panel only shows one opaque row named after the submodule directory.
- Opening that row runs `git diff HEAD -- <submodule>`, which is empty for
  uncommitted files inside the submodule, and shows only a `Subproject commit`
  line when the submodule HEAD moved. The user cannot see what changed.
- The submodule's own working tree, index, and commits are not reachable from
  the panel at all.

The result: a user with changes in `client/packages/shared_ui` sees a mysterious
"modified" entry with no diff, and has no way to inspect or commit the actual
changes.

## Goals

- Make every submodule that has changes reachable as its own source-control
  repository, reusing the existing status/diff/stage/commit flow.
- Show the submodule's real changed files, not an empty gitlink diff.
- Default to showing only submodules that have changes, so the selector stays
  short in a repository with many submodules.
- Keep the parent repository's gitlink behavior intact: the pointer update can
  still be staged and committed from the parent.
- Work on local, WSL, and SSH backends.

## Non-Goals

- Recursively expanding nested submodules (a submodule's own submodules).
- Flattening submodule files into the parent repository's change tree.
- Discovering or listing clean submodules (no changes).
- Changing how `discardAll` treats gitlinks.
- A dedicated submodule manager UI (add/remove/update URLs).

## Behavior

### Parent repository

- A changed submodule remains one row in the parent change tree, marked as a
  submodule with a distinct icon and a `Submodule` tooltip/label. Its `M` badge
  and checkbox are unchanged: checking it stages the gitlink, and committing
  commits the pointer update.
- Clicking the submodule row, or choosing its "open diff" action, navigates to
  that submodule's repository view instead of opening an empty diff.
- "Discard" is disabled for submodule rows. Discarding a gitlink can reset the
  submodule pointer and does not discard the files the user thinks it will.
  The UI explains that submodule changes must be discarded inside the
  submodule repository.

### Submodule selector

- When the active workspace root has changed submodules, a second row of chips
  appears under the workspace-root chips, labelled `Submodules`.
- Only changed submodules are listed. Each chip shows the directory basename,
  a dirty indicator, and (once loaded) the number of changes in that submodule.
- Selecting a chip switches the body to that submodule's `GitCubit`. The parent
  root chip stays selected, so the relationship is visible.
- Selecting a workspace-root chip returns to the parent repository.
- The selected submodule is identified by its absolute path; the parent root is
  always the workspace root that contains it.

### Submodule repository view

- The body is the existing `_GitRepoBody`, backed by a `GitCubit` whose
  `repoRoot` is the submodule directory. Branch header, commit box, change tree,
  staging, discard, diff, and graph all operate on the submodule only.
- If the submodule has no local changes but its pointer changed in the parent
  (the user already committed inside it), the body shows a banner: the pointer
  is updated in the parent and must be committed there.
- If the submodule directory is not an initialized repository, the body shows a
  "submodule not initialized" hint instead of the generic "not a repository"
  view, and does not offer `git init`. An optional action runs
  `git submodule update --init -- <path>` in the parent repository.

### Refresh

- The panel reports the selected submodule path through the existing
  `selectedGitRoot` channel, so the lifecycle fast-path refreshes it.
- `GitRepoStore.refreshAll`:
  - Refreshes the selected submodule at the normal cadence.
  - Refreshes other changed submodules at the existing
    `backgroundRefreshInterval` (30s), keeping their chip counts warm without a
    process storm.
  - Derives the changed-submodule paths from each root cubit's status. No new
    `git submodule` discovery command is required: `git status --porcelain=v2`
    already returns every changed submodule.
  - Continues to refresh the parent roots on the existing schedule.
- A submodule mutation refreshes only that submodule's cubit. Switching back to
  the parent chip triggers a manual parent refresh, so the gitlink row and chip
  counts update then.

## Design

### 1. Parse submodule entries (`models/git_status.dart`, `services/git/git_service.dart`)

`GitFileChange` gains:

```dart
final bool isSubmodule;
final bool submoduleCommitChanged; // porcelain v2 <sub> 'C'
final bool submoduleWorktreeDirty; // porcelain v2 <sub> 'M' or 'U'
```

`_parseTrackedEntry` already receives the full porcelain v2 line. For entry
types `1` and `2`:

- `sub` is `parts[2]`, formatted `S<c><m><u>` for submodules and `N...` for
  ordinary entries.
- `isSubmodule` is `sub.startsWith('S')` or the recorded mode (`parts[3]`) is
  `160000`.
- `submoduleCommitChanged` is `sub.length > 1 && sub[1] == 'C'`.
- `submoduleWorktreeDirty` is
  `(sub.length > 2 && sub[2] == 'M') || (sub.length > 3 && sub[3] == 'U')`.
  Explicit indices avoid matching the leading `S`.

`copyWith`, `props`, and all constructors preserve the new fields. Existing
call sites keep compiling because the fields default to `false`.

### 2. Submodule paths in the store (`services/git/git_repo_store.dart`)

Add a helper that turns a parent status into absolute submodule roots:

```dart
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
    final subRoot = pathContext.normalize(pathContext.join(root, change.path));
    if (seen.add(subRoot)) yield subRoot;
  }
}
```

`refreshAll` keeps its current root-cadence logic, then:

- Resolve the fast root exactly as today: `activeRoot` when it is one of
  `roots`, otherwise the first root. Refresh that root every call; refresh the
  other roots when `backgroundRefreshInterval` is due.
- If `activeRoot` is not one of `roots` (i.e. the panel is showing a submodule),
  refresh that submodule cubit every call as well.
- For every root, refresh each changed submodule cubit when the background
  interval is due. `cubitFor` creates it on first sight, so a newly dirty
  submodule is warmed even before the panel opens it. The selected submodule is
  already covered by the explicit fast-path above and is not double-refreshed.

The store's LRU eviction for status cubits now mirrors the graph path: skip
cubits with `hasActiveListeners`, and pause eviction when every cubit is pinned.
The default `maxRetained` stays 8 because only changed submodules get cubits;
pinning prevents closing a cubit a chip or the body is using.

### 3. Pin the cubit while a view uses it (`cubits/git_cubit.dart`)

Copy the `GitGraphCubit` listener-registration pattern:

```dart
bool get hasActiveListeners => _activeListeners.isNotEmpty;
void addListener(void Function() listener) => _activeListeners.add(listener);
void removeListener(void Function() listener) => _activeListeners.remove(listener);
```

A small `_CubitPin` stateful wrapper registers/unregisters around each chip and
the body. This is the same mechanism the graph panel uses; it prevents the LRU
from closing a cubit that a `BlocProvider.value` is still displaying.

### 4. Panel state and layout (`widgets/git/git_source_control_panel.dart`)

`_GitSourceControlPanelState` gains `String? _selectedSubmodule` (relative path
inside the active root).

Build:

1. Resolve the active workspace root as today.
2. Watch the parent cubit's status and derive the changed submodule paths
   (deduplicated, stable order: status order).
3. Compute `effectiveSubmodule` as `_selectedSubmodule` only if it is still in
   that set; otherwise `null`. Do not call `setState` during build — a stale
   selection simply falls back to the parent.
4. Render:
   - `_RepoSelector` when there is more than one workspace root (unchanged).
   - `_SubmoduleSelector` when the set is non-empty.
   - `_GitRepoBody` keyed by
     `ValueKey('git-repo:$activeRoot:${effectiveSubmodule ?? ''}')`.
5. The body cubit is `_cubitFor(join(activeRoot, effectiveSubmodule))` when a
   submodule is selected, otherwise the parent cubit.
6. `_reportActiveRoot` reports the submodule absolute path when one is selected,
   so refresh cadence follows the visible repository.

`_SubmoduleSelector` mirrors `_RepoSelector`/`_RepoChip`:

- Each chip wraps its submodule cubit in `BlocProvider.value` + `BlocSelector`
  for the change count, and in `_CubitPin`.
- A dirty dot is shown while the submodule cubit has not loaded yet; once
  loaded, show the numeric badge like the root chips.
- Selecting a chip sets `_selectedSubmodule` and calls
  `_cubitFor(subRoot).refresh(manual: true)`.

`_GitRepoBody` gains:

- `bool isSubmodule`.
- `VoidCallback? onOpenSubmodule` (parent body) and `String? parentRoot` /
  `String? submoduleRelativePath` (submodule body).
- `bool parentPointerChanged`: the panel passes this from the parent gitlink
  entry (`submoduleCommitChanged`).
- In `_openDiff`, if `change.isSubmodule`, call `onOpenSubmodule` with the
  relative path and return; otherwise run the existing diff flow.
- In `_confirmDiscard`, if `change.isSubmodule`, show the "discard inside the
  submodule" toast and return. `_discardSelected` therefore inherits the guard.
- When `isSubmodule && !state.isRepository`, render the uninitialized hint
  instead of the generic `notARepository` view with `git init`.
- When `isSubmodule` and the submodule has no changes but
  `parentPointerChanged` is true, render the pointer banner above the change
  tree.

### 5. Change row rendering (`widgets/git/git_change_tile.dart`)

For `change.isSubmodule`:

- Use a repository/submodule icon instead of `FileIconWidget` (for example
  `Icons.account_tree_outlined`).
- Keep the `M` badge.
- Add a tooltip that names it as a submodule and says clicking opens the
  submodule repository.

No tree-shape changes: the row is still a file row in the parent tree.

### 6. Localization (`i18n/git_en.i18n.json`, `i18n/git_zh.i18n.json`)

Add neutral keys:

- `submodules` — `Submodules` / `子模块`
- `submoduleTooltip` — explains that the entry is a submodule and opens its own
  repository
- `submoduleUninitialized` — hint for an uninitialized submodule
- `submodulePointerChanged` — banner for a clean submodule whose parent pointer
  changed
- `discardSubmoduleHint` — explains that discard must happen inside the
  submodule

Regenerate with `cd client && dart run tool/generate_l10n.dart`.

### 7. Optional initialization action

If included, add `GitService.initSubmodule(dir, relativePath)` running
`git submodule update --init -- <relativePath>` and a `GitCubit` wrapper that
runs it on the parent root and refreshes both parent and submodule. The button
only appears in the uninitialized submodule view.

## Files Touched

- `client/lib/models/git_status.dart` — submodule fields.
- `client/lib/services/git/git_service.dart` — parse `<sub>` and mode.
- `client/lib/services/git/git_repo_store.dart` — submodule roots in
  `refreshAll`; pinned eviction.
- `client/lib/cubits/git_cubit.dart` — active-listener registration.
- `client/lib/widgets/git/git_source_control_panel.dart` — submodule selector,
  selection state, body wiring, guards.
- `client/lib/widgets/git/git_change_tile.dart` — submodule icon/tooltip.
- `client/lib/i18n/git_en.i18n.json`, `client/lib/i18n/git_zh.i18n.json` —
  strings.
- Tests under `client/test/services/git/`, `client/test/widgets/git/`, and
  `client/test/cubits/` as needed.

## Testing

- `git_service_test.dart`:
  - `1 .M S..U 160000 ... client/packages/shared_ui` produces an unstaged
    `GitFileChange` with `isSubmodule: true`,
    `submoduleWorktreeDirty: true`, `submoduleCommitChanged: false`.
  - `1 .M SC.. 160000 ...` produces `submoduleCommitChanged: true`.
  - A normal file entry keeps all submodule fields `false`.
- `git_repo_store_refresh_test.dart`:
  - A parent status with two changed submodules refreshes both at background
    cadence and the selected submodule every call.
  - A cubit with an active listener is not evicted when the LRU overflows.
- Widget tests:
  - Parent status with a submodule entry renders the submodule chip.
  - Tapping the chip shows the submodule's change tree.
  - Tapping the submodule row in the parent tree selects the chip instead of
    opening an empty diff.
  - Tapping the parent root chip returns to the parent view.
  - Discard on a submodule row shows the guard message and runs no git command.
- Run `cd client && flutter analyze` and the focused test files through
  `dart run tool/run_tests.dart` (never `flutter test` directly).

## Risks

- **Submodule state in porcelain v2**: the `<sub>` field is the only signal used
  to classify an entry. If a Git version omits it, the mode `160000` fallback
  still classifies the entry; commit/worktree flags default to false.
- **Detached HEAD**: submodules commonly sit on a detached HEAD. The existing
  header shows `HEAD` and commits are allowed; this design does not add a
  special guard. Users who commit there are doing a normal detached-HEAD commit.
- **Stale parent counts**: while a submodule is selected, its parent root
  refreshes on the 30s cadence. Switching back to the parent triggers a manual
  refresh, so the gitlink row is current when the user acts on it.
- **Many dirty submodules**: each dirty submodule gets a cubit. Pinning prevents
  closing visible ones; the LRU still bounds memory. The 30s background cadence
  bounds process churn.
