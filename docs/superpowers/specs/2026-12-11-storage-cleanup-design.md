# Storage Cleanup (disk maintenance for session data)

Date: 2026-12-11
Status: Approved for planning

## Problem

Session data is never reclaimed. Measured on this machine on 2026-12-11, one
workspace (`~/.local/share/com.hhoa.teampilot/workspace/workspaces/<id>/sessions`):

| Metric | Value |
|---|---|
| Total | 46 GB |
| Session directories | 1,869 |
| Files | 453,162 |
| Free disk at the time | 25 GB (98% used) |

Split: `runtime/` 33 GB, `rewind/` 14 GB. The largest contributors are CLI
state that is either disposable (debug logs, plugin caches copied per session)
or belongs to sessions nobody will open again:

| Path | Size |
|---|---|
| `runtime/qoder-cn/logs/runs/*/qodercli.log` | 3.5 GB (three files alone: 1.1 + 1.1 + 0.4 GB) |
| `runtime/opencode/opencode.db` | 4.0 GB |
| `runtime/cursor/home/.cursor/chats/**/store.db` | 6.1 GB |
| `runtime/codex/{plugins,cache}` | 4.9 GB (the same pptx/docx template asset copied 90×) |
| `runtime/codebuddy/{logs,traces}` | 2.5 GB |
| `rewind/personal/objects/pack` | 2.4 GB across 383 packs |

There is no way to reclaim any of it from the app. Deleting a session from the
sidebar removes its directory (`SessionRepositoryFs.deleteSessionDir`,
`client/lib/repositories/session_repository_fs.dart:89`), but that is per
session, requires opening the workspace, and gives no total, no preview, and no
"clear the disposable parts but keep the session" option.

## Goals

1. One settings page that shows what TeamPilot stores on the home plane, broken
   down by cleanup category, with byte totals.
2. Delete old sessions by a retention window chosen from chips
   (`早于 7 天 / 30 天 / 90 天 / 1 年 / 更多`), default 30 days.
3. Clear disposable CLI state (logs, traces, per-session cache copies)
   **without** touching session history.
4. Work against whichever plane the home lives on: local, or remote over SSH
   (remote shows counts instead of bytes — see §5).
5. Optional automatic clearing of the disposable categories every 7 days,
   **default off**.
6. Never delete a running, open, or pinned session; never traverse a symlink.

## Non-goals

- Free/used disk space reporting (no cross-platform API in Dart; would need
  per-platform process calls).
- Compacting `rewind` git object packs (`git gc` on 383 packs; low payoff, high
  latency).
- Deleting the shared global CLI cache (`workspace/cache/cli/{tool}/…`). Every
  session inherits it, so removing it forces a re-download for all of them.
- Deleting per-CLI conversation databases for **kept** sessions
  (`opencode.db`, cursor `store.db`, `codex/logs_2.sqlite`). They are the CLI's
  own history; they are reclaimed only when the session itself is deleted.
- Remote scheduling. Auto-clean runs on the device that owns the home plane.

## UX

Settings gains a section: `ConfigSection.storage`, route `/config/storage`,
icon `Icons.storage_outlined`, registered in
`client/lib/pages/config/config_workspace.dart:368` and
`client/lib/router/app_router.dart` next to `logs`.

Page layout, top to bottom:

1. **Header** — `TeamPilot 数据占用 46.2 GB · 1869 个会话`.
   While scanning: `正在计算… 823/1869` with a determinate progress bar.
   When the plane cannot measure bytes: `1869 个会话` and no byte figure.
2. **Time chips** — `早于 7 天`, `早于 30 天` (default), `早于 90 天`,
   `早于 1 年`, `更多`. `更多` opens a small dialog with a days field
   (5–3650). The chosen chip scopes **all three** categories — 旧会话,
   会话运行日志, CLI 缓存副本 — and stays independent of the checkboxes; it
   persists (§7). A muted hint under the chips states
   `时间范围作用于以下全部三类。`.
3. **Checklist** — each row: checkbox, title, subtitle, right-aligned size
   (`—` when unmeasurable), and for 旧会话 an expand chevron:
   - `旧会话` — `N 个会话（早于 30 天）`. Expanded: grouped by workspace, one
     row per session: title, last used (`updatedAt`), size. Pinned sessions are
     hidden from the list entirely (they are never deleted).
   - `会话运行日志` — `各会话的 CLI 日志与 trace · 早于 30 天`
   - `CLI 缓存副本` — `各会话的 CLI 缓存副本 · 早于 30 天`
4. **Footer** — `清理` (filled, disabled when nothing is selected or a run is in
   progress), `刷新` (re-scan). Default selection is 会话运行日志 + CLI 缓存副本;
   旧会话 is **unchecked** because it is the only destructive item.
5. **Auto-clean card** — switch (default off), description
   `每 7 天启动时自动清理日志与缓存，不含会话`, and `上次自动清理：…`.

Confirm dialog before deleting: `将删除 42 个会话、释放 15.8 GB。此操作不可恢复。`
with `取消` / `删除`. When only disposable categories are selected the dialog
says `将清理日志与缓存，释放 12.4 GB。会话历史不受影响。`.

After a run: result banner `已释放 12.4 GB`（plus `跳过 3 个运行中的会话` when
applicable）, failures listed with their path and error.

## Categories and path rules

All paths are relative to one session directory
(`workspace/workspaces/{workspaceId}/sessions/{sessionId}/`). The runtime tree
has three shapes (`docs/workspace-storage-layout.md`):

```
runtime/{tool}/…
runtime/{memberId}/{tool}/…
runtime/_shared/{tool}/…
```

A path is disposable only when the CLI that owns the tool directory declares it
through `SessionCleanupCapability`:

```dart
List<String> get disposableLogPaths;     // regenerable log output
List<String> get disposableCachePaths;   // per-session cache mirrors
List<String> get protectedRuntimePaths;  // wins over a broader disposable parent
```

Paths are relative to the owning tool root under `runtime/` and match
themselves and every descendant. `protected` wins, then cache, then log, and
finally any `*.log` file. **Deletion is decided by the owning agent, never by a
global path-name list; a CLI that does not register the capability is never
touched.**

| Category | Declared paths | Kind |
|---|---|---|
| 会话运行日志 | `disposableLogPaths` + any `*.log` file | tree / file |
| CLI 缓存副本 | `disposableCachePaths` | tree / file |

Everything else under `runtime/` is kept: `skills/`, `plugins/` (non-cache),
`agents/`, `sessions/`, `projects/`, `*.db`, `state_*.sqlite`, `thread_history_*`.

`rewind/` is never touched by the disposable categories. It is removed only as
part of deleting the session directory.

**The retention window scopes all three categories.** Category byte totals for
会话运行日志 and CLI 缓存副本 are computed only over sessions whose `updatedAt`
is before the cutoff, and cleanup skips the logs/caches of sessions newer than
the cutoff (busy sessions are still skipped everywhere). The header total stays
all-time: it describes everything stored, not what a run would free.

## Safety rules

1. **Skip running or open sessions** — `ChatCubit.isSessionRunning(id)`
   (`client/lib/cubits/chat_cubit.dart:3402`) or an open workbench tab. Applies
   to every category, and is re-checked immediately before each deletion.
2. **Never delete a pinned session** (`session.json` → `pinned`).
3. **Never traverse a symlink.** Every path is checked with `lstat` first:
   - a symlink is removed as a link (never recursed into, never its target);
   - a directory is recursed only when `lstat` says it is a real directory.
   This matters because the session `plugins/cache` / `skills` / `plugins`
   entries are links into the shared workspace/global cache
   (`docs/workspace-storage-layout.md`, "CLI config inheritance"). Following one
   would delete cache shared by every session.
4. **Session deletion goes through the repository** —
   `SessionRepository.deleteSession` (`client/lib/repositories/session_repository.dart:1476`),
   which also destroys CLI state, updates `sessions-index.json`, the manifest,
   and notifies the sidebar. Never `removeRecursive` a session directory
   directly from this feature.
5. **Only declared paths.** No wildcard deletion outside the owning agent's
   declared lists; the disposable categories never touch `session.json`, `bus/`,
   or workspace files.
6. **Best-effort per item.** One failure is recorded and the run continues.

## Data model

```dart
enum StorageCategory { oldSessions, runtimeLogs, cliCaches }

class SessionUsage {
  final String workspaceId, sessionId, title;
  final int updatedAt;      // session.json updatedAt, not dir mtime
  final bool pinned, running;
  final int bytes, runtimeBytes, rewindBytes;
}

class CategoryUsage {
  final StorageCategory category;
  final int bytes;          // 0 when unsupported
  final int itemCount;      // sessions / files+dirs matched
  final bool measurable;    // false on remote planes
}

class StorageUsage {
  final int totalBytes, sessionCount;
  final Map<StorageCategory, CategoryUsage> categories;
  final List<SessionUsage> sessions;   // excludes pinned
}

class CleanupReport {
  final int releasedBytes, deletedSessions, deletedPaths, skippedRunning;
  final List<CleanupFailure> failures; // path + message
}
```

## Scanning

`StorageScanService.scan()` reports progress as `StorageScanProgress(stage,
done, total)` in two stages:

1. **`enumerating`** — enumerate workspace dirs
   (`WorkspaceLayout.workspacesDir`) → each `sessions/` → each session dir
   containing `session.json`, then read the session document once
   (`SessionRepository.loadSessionListForWorkspace(workspaceId)`,
   `client/lib/repositories/session_repository.dart:411`, returns
   `SessionListEntry` with `display`, `updatedAt`, `pinned`). `total` counts
   workspaces, then sessions.
2. **`measuring`** — measure each session tree with `DirectorySizer` and split
   the result into `runtime/`, `rewind/`, and everything else. `total` counts
   sessions.
3. Aggregate into `StorageUsage`.

`DirectorySizer.walk(fs, root, {onProgress, isCancelled})` is a plain recursive
walk over the `Filesystem` port (`listDir` + `lstat`), not a `du` subprocess:

- `followLinks: false` semantics: symlinks contribute 0 bytes and are not
  descended into.
- Emits `(bytesSoFar, entriesDone)` at most about every 100 ms (time-throttled,
  so a fast tree does not rebuild the header per entry); checks `isCancelled`
  between directories.
- Must be cancellable and must not allocate the whole tree: one directory
  level at a time, no accumulated entry list. On local planes it runs in a
  worker isolate (see below); the fallback runs in the UI isolate.

Cost on the measured tree: 453k `lstat` calls, ≈5–10 s warm. Acceptable because
it is cancellable and only runs on page entry / 刷新 / after cleanup.

### Remote planes

`Filesystem.isRemote` is true when the home is an SSH/Termux host. Per-file
`lstat` over SFTP for 453k files is minutes, so on remote:

- categories report `itemCount` only, `measurable: false`, `bytes: 0`;
- the header omits the byte total;
- `旧会话` still lists sessions (from `session.json`, cheap) and deletion works;
- the 旧会话 list rows show last-used but no size.

The page states this once: `远程主机不计算大小，只统计数量`.

## Scan cache, resume, and the worker isolate

Per-session measurements are cached at `ui/storage-scan-cursors.json` under
`<teampilotRoot>`. The file is a whole-map JSON document,
`{"version":1,"sessions":{"{workspaceId}/{sessionId}": {…}}}`, written with one
atomic write per batch. A cursor stores the measured `bytes`, the
`logBytes`/`cacheBytes` split, the `session.json` `updatedAt`, the `runtime` and
`rewind` directory mtimes, and `scannedAtMs`.

A cached entry is reused only when the session's `updatedAt` and both directory
mtimes are unchanged **and** the session has been idle for more than two days
(`storageScanCursorFreshWindow`). The idle rule matters because a directory
mtime does not change when a log file inside it grows, so matching mtimes alone
would keep reporting stale bytes for a session that is still active.

There is a second reuse path for active sessions: a cursor is also reused when
it was written by a scan at most 10 minutes ago (`_freshReuseWindow`) and the
`updatedAt`/`runtime`/`rewind` mtimes still match. Without it every page open
re-measures the handful of most recently active sessions (~18 s on a large
plane) because they never satisfy the two-day idle rule. The 10-minute window
accepts a slightly stale byte count in exchange for not re-walking hundreds of
thousands of files; it only affects the displayed number — cleanup decisions
read fresh sizes and never cached ones. 强制重算 (`force: true`) bypasses both
reuse paths and measures every session.

The reuse decision is made for every session before measuring starts, and the
reusable majority is reported first. Results stay keyed by the original
enumeration index, so the session list and `oldSessionCandidates` keep their
order even though measurement runs cached-first.

**Resume.** Cursors are flushed every 25 measured sessions and once more on
cancel, so a cancelled scan continues from where it stopped the next time the
page is opened. A cursor is written only for a session whose measurement
completed, so a partially walked directory is never cached.

**Prune.** After a complete, non-cancelled scan, entries whose session no longer
appears in the enumerated set are dropped (`prune(activeKeys)`), so deleted
sessions do not leave stale rows behind.

**Worker isolate.** On local planes the measuring walk runs inside a
`teampilot_isolate` worker (`WorkerLauncher`), so the UI isolate never blocks on
the 453k `lstat` calls. Remote planes stay on the `Filesystem` port in-process
because SFTP cannot cross an isolate boundary. If the worker fails to start or
dies mid-run, the scan falls back to the in-process walk and logs a warning.

## Cleanup

`StorageCleanupService.run(CleanupRequest, {onProgress, isCancelled})`:

1. Snapshot the current `StorageUsage` (the cubit already holds it).
2. For `oldSessions`: candidates where `updatedAt < now - cutoffDays`, not
   pinned, not running/open. Delete one at a time via
   `SessionRepository.deleteSession`; count successes and failures. Deleting a
   session also removes its `rewind/` and its `runtime/`.
3. For `runtimeLogs` and `cliCaches`: for every remaining session (skipping
   running/open ones), walk `runtime/` with the depth-capped matcher, `lstat`
   each candidate, then `removeRecursive` (real dir) or unlink (symlink/file).
   Track released bytes from the `lstat` size accumulated during the walk.
4. Return a `CleanupReport`; the cubit re-scans afterwards.

Order is sessions first, then the disposable categories over the survivors, so
the run never measures directories it is about to delete.

Cancellation stops the loop between sessions; already-deleted items stay
deleted (the report reflects what happened).

## Auto-clean

- Setting lives on the home plane at `ui/storage-maintenance.json`:
  ```json
  { "autoEnabled": false, "lastRunAt": 0, "cutoffDays": 30 }
  ```
- Trigger: after the home storage is ready in `client/lib/app/app_shell.dart`,
  if `autoEnabled` and `now - lastRunAt >= 7 days`, run
  `CleanupRequest(categories: {runtimeLogs, cliCaches}, cutoffDays)` in the
  background. It never deletes sessions.
- On completion (success or failure) write `lastRunAt` and log a one-line
  summary through `AppLogger`. No toast, no notification.
- The switch takes effect on the next app start; no timer is scheduled.

## Code layout

```
client/lib/services/storage_maintenance/
  directory_sizer.dart                     # cancellable, link-safe walk
  storage_usage_models.dart
  storage_scan_service.dart
  storage_cleanup_service.dart
  storage_maintenance_settings_store.dart
client/lib/cubits/storage_maintenance_cubit.dart
client/lib/pages/config/storage_config_section.dart
client/lib/i18n/storage_en.i18n.json
client/lib/i18n/storage_zh.i18n.json
```

Wiring:

- `ConfigSection.storage` in `client/lib/cubits/config_cubit.dart:6` (+
  `routeSegment`, `title`), the hub entry and the `switch` in
  `client/lib/pages/config/config_workspace.dart`, and the route in
  `client/lib/router/app_router.dart`.
- Wiring: the section builds its cubit locally with
  `BlocProvider(create:)` from the providers already in the tree
  (`RepositoryProvider<HomeStorage>`, `RepositoryProvider<SessionRepository>`,
  `BlocProvider<ChatCubit>`, `BlocProvider<WorkbenchCubit>` — see
  `client/lib/main.dart:583` onward), so no `app_shell` constructor changes are
  needed and the cubit is disposed with the page.
- Auto-clean is a free function `runScheduledStorageCleanup(...)` called once
  from `client/lib/app/team_pilot_bootstrap.dart:231`, next to
  `shell.warmStartupCaches()`, after the splash has handed over to the first
  painted frame. It needs only `shell.homeStorage`, `shell.sessionRepo`,
  `shell.chatCubit`, `shell.workbenchCubit`.
- New `AppKeys`: `configStorageSectionButton`, `storageCleanupButton`,
  `storageRefreshButton`, `storageAutoCleanSwitch`, `storageConfirmDialog`,
  `storageConfirmDeleteButton`.

Strings go through `context.l10n.storage.*` and are generated with
`cd client && dart run tool/generate_l10n.dart` (en/zh key parity is validated
by the script). Generic copy only; no CLI names in strings beyond the category
subtitles, which name generic path kinds (`cache`, `logs`, `*.log`).

## Testing

| Test | Covers |
|---|---|
| `directory_sizer_test.dart` | byte totals; symlink contributes 0 and is not descended; cancellation returns early; missing root → 0 |
| `storage_scan_service_test.dart` | runtime/rewind/other split; `updatedAt` from `session.json`; pinned excluded from candidates but counted in totals; running session flagged |
| `storage_cleanup_service_test.dart` | only declared paths deleted; a path outside a tool's declaration survives (`skills/x/logs`); symlink unlinked but target intact; session deletion goes through the repository fake; failures aggregated and the run continues; running/open skipped |
| `storage_maintenance_cubit_test.dart` | idle → scanning → ready; chip change re-filters without re-scan; selection toggles enable/disable 清理; running → done → re-scan |
| `storage_config_section_test.dart` | chips independent of category selection; `清理` disabled with empty selection; confirm dialog text for both modes; `—` shown on remote |

Use `setUpTestAppStorage()` / `tearDownTestAppStorage()` and the fakes in
`client/test/support/post_frame_test_harness.dart`. Run with
`cd client && dart run tool/run_tests.dart <paths>`; `flutter analyze` for the
inner loop.

## Risks

- **A wrong match deletes user data.** Mitigated by the depth cap, the exact
  suffix whitelist, `lstat`-before-delete, and never following links.
- **Deleting a session whose CLI is running.** Mitigated by the running/open
  check plus a re-check immediately before each deletion; a session launched
  from another device is not visible here — the confirm dialog says the deletion
  is irreversible, and a live CLI writing into a removed directory fails
  visibly rather than silently.
- **Scan cost on a huge tree.** Cancellable, progress-reporting, and skipped on
  remote planes.
- **Auto-clean surprising the user.** Off by default, disposable categories
  only, 7-day floor.
