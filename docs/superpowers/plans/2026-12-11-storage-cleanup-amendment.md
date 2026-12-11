# Storage Cleanup — Amendment: incremental scan, resume, isolate, Tp UI

Date: 2026-12-11
Status: Approved for execution
Supersedes: the perf/UI parts of `2026-12-11-storage-cleanup.md`; design intent
still `docs/superpowers/specs/2026-12-11-storage-cleanup-design.md`.

Reference implementation to mirror: the token-usage scan
(`client/lib/services/usage/session_usage_sync_service.dart`,
`json_usage_cursor_store.dart`, `usage_sync_control.dart`,
`usage_data_worker.dart`). Same concepts: a target provider, a persisted cursor
store that gives incremental scans and resume, a cancel token, progress
callbacks, a result object with `inserted/skipped/errors/cancelled`, and a
worker isolate for CPU/IO-heavy work.

## Why

1. `DirectorySizer` runs on the UI isolate and calls `LocalFilesystem.lstat`,
   which is **synchronous** (`typeSync` + `statSync`). 453k entries ⇒ jank.
2. Nothing is cached: every visit re-walks all 1,869 sessions (≈5–10 s warm,
   minutes cold).
3. Cancelling loses all work; a second visit starts from zero (no resume).
4. Progress starts at `0/0` during session enumeration and freezes inside a
   large session.
5. The page is hand-rolled Material, not the `Tp*` design system.

## Task P1 — async lstat, non-blocking walk, honest progress

**Files**
- Modify `client/lib/services/io/local_filesystem.dart` (`lstat` → async ops)
- Modify `client/lib/services/storage_maintenance/directory_sizer.dart`
- Modify `client/lib/services/storage_maintenance/storage_scan_service.dart`
- Modify `client/lib/services/storage_maintenance/storage_usage_models.dart` (progress stage)
- Modify `client/lib/cubits/storage_maintenance_cubit.dart` (emit cadence)
- Tests: `test/services/io/local_filesystem_test.dart`,
  `test/services/storage_maintenance/directory_sizer_test.dart`,
  `test/services/storage_maintenance/storage_scan_service_test.dart`,
  `test/cubits/storage_maintenance_cubit_test.dart`

**Interfaces**
- `LocalFilesystem.lstat` uses `await FileSystemEntity.type(path, followLinks: false)`
  and, for files, `await File(path).stat()` — no `*Sync` calls.
- `enum StorageScanStage { enumerating, measuring }`
- `StorageScanProgress { stage, done, total, bytes, fromCache }`
- `StorageScanService.scan({onProgress, isCancelled, bool force = false})`
  emits `enumerating` (workspaces done / total) before measuring, then
  `measuring` per session starting at the **first** session.

**Steps**
1. Test: `lstat` returns size for a file, null size for a link, and does not
   block — assert via a `LocalFilesystem` over a temp tree (existing file's
   tests already create one).
2. Implement async `lstat`; keep the link-aware contract.
3. Test: sizer emits at least one `onProgress` for a tree of 400 files, and
   the final measure equals the exact byte sum.
4. Implement: progress throttled by **elapsed time** (≥100 ms) or every 200
   entries, whichever hits first; keep the `await Future<void>.delayed(Duration.zero)`
   yield but make it conditional on elapsed time, not entry count.
5. Test: scan reports `enumerating` with growing `done`, then `measuring`
   whose first `done == 1`.
6. Implement in `scan()`: emit after each workspace during enumeration; pass a
   byte-progress callback from the sizer.
7. Cubit: replace the `done % 25` gate with "emit if ≥100 ms since last emit,
   or `done == total`". Test that a 3-session scan produces ≥3 progress states
   and the last has `done == total`.
8. `flutter analyze` + run the four test files.

**Acceptance:** scrolling/animations stay smooth during a scan; header shows
`正在枚举会话… N/M` then `正在计算… 1/N` and moves.

## Task P2 — cursor store: incremental scan, resume, prune

**Files**
- Create `client/lib/services/storage_maintenance/storage_scan_cursor_store.dart`
  (interface + JSON impl, batched writes)
- Create `client/lib/services/storage_maintenance/storage_scan_cursor.dart` (model)
- Modify `client/lib/services/storage_maintenance/storage_scan_service.dart`
- Modify `client/lib/cubits/storage_maintenance_cubit.dart`
- Modify `client/lib/pages/config/storage_config_section.dart` (show reuse count)
- Add path `AppPaths.storageScanCursorsJson` → `<root>/ui/storage-scan-cursors.json`
- Tests: cursor store, scan reuse, prune, resume-after-cancel

**Cursor**
```json
{"version":1,"sessions":{"<workspaceId>/<sessionId>":{
  "bytes":0,"logBytes":0,"cacheBytes":0,
  "sessionUpdatedAt":0,"runtimeMtimeMs":0,"rewindMtimeMs":0,"scannedAtMs":0}}}
```

**Reuse rule** (the only place cache correctness is decided):
```dart
bool reusable(StorageScanCursor? c, SessionRef s, int runtimeMtime, int rewindMtime, DateTime now)
  => c != null
  && c.sessionUpdatedAt == s.updatedAt
  && c.runtimeMtimeMs == runtimeMtime
  && c.rewindMtimeMs == rewindMtime
  && s.updatedAt < now.subtract(const Duration(days: 2)).millisecondsSinceEpoch;
```
Rationale: directory mtime changes when children are added/removed but not when
a log file grows, so a cache hit is only trusted for sessions untouched for
two days. Any session active in the last 48 h is always measured.

**Steps**
1. Test cursor store: missing file → empty; `saveBatch` then `read` round-trips;
   corrupt JSON → empty; `prune` drops ids not in the active set and returns the
   count; a batch of 3 writes the file once (assert by counting `atomicWrite`
   through a recording `Filesystem` fake).
2. Implement `JsonStorageScanCursorStore` with a `LockPool`-serialized
   `saveBatch(Map<String, StorageScanCursor>)`, one `atomicWrite` per batch.
3. Test scan reuse: prime the store for one session with matching mtimes; scan →
   that session contributes cached bytes, `fromCache` counts 1, and the sizer is
   not asked to walk its directory (inject a recording sizer fake). Mismatch in
   `runtimeMtimeMs` → re-measured.
4. Implement reuse in `scan()`: for each session read the cursor, `lstat`
   `runtime`/`rewind` (2 calls) to get mtimes, apply `reusable`.
5. Test: `force: true` ignores cursors entirely.
6. Test resume: cancel after the first session (a cancelling sizer), then scan
   again without `force` → the first session is served from cache and the scan
   completes over the rest ("断点续传").
7. Implement batched persistence every 25 measured sessions and on
   cancel/complete; prune cursors for session ids no longer on disk after a
   complete scan.
8. Cubit: expose `cacheHits`; `refresh()` keeps cache, add
   `recalculate()` that calls `scan(force: true)`. Section shows
   `已复用 N 个会话的缓存` when `cacheHits > 0`, and a `重新计算` action.
9. Analyze + tests.

**Acceptance:** second visit to the page is instant when nothing changed; the
扫 progress is resumable; `重新计算` produces a full re-walk.

## Task P3 — walk on a worker isolate (local plane)

**Files**
- Create `client/lib/services/storage_maintenance/storage_scan_worker.dart`
  (top-level `WorkerMain`, entry-point annotated)
- Create `client/lib/services/storage_maintenance/storage_scan_worker_client.dart`
- Modify `storage_scan_service.dart` (use the client when `!fs.isRemote`)
- Modify `storage_config_section.dart` wiring (pass the launcher)
- Tests: `test/services/storage_maintenance/storage_scan_worker_test.dart`
  via `DirectWorkerLauncher`

**Protocol** (must mirror `usage_data_worker.dart` style: `WorkerBootstrap`
start payload, host port events, command port for cancel)

Start:
```dart
final class StorageScanWorkerStart {
  const StorageScanWorkerStart({required this.root, required this.toolIds, required this.sessions});
  final String root;                 // teampilotRoot
  final List<String> toolIds;
  final List<StorageScanWorkerSession> sessions; // id, workspaceId, dir
}
```
Events: `ScanWorkerProgress{done,total,bytes}`, `ScanWorkerResult{workspaceId,sessionId,bytes,logBytes,cacheBytes,runtimeMtimeMs,rewindMtimeMs}`, `ScanWorkerDone{errored}`.
Commands: `ScanWorkerCancel()`.

**Steps**
1. Test: spawn the worker with `DirectWorkerLauncher` over a temp tree with two
   sessions; assert two `ScanWorkerResult`s with the same byte split the
   in-process sizer produces, then `ScanWorkerDone`.
2. Implement `storageScanWorkerMain` — inside the isolate construct
   `LocalFilesystem(pathContext: p.context)`, `StoragePathRules(toolIds: …)`,
   `DirectorySizer()`, and reuse the **same** classification/measure code (no
   duplicated walker).
3. Test: a cancel command stops before the second session and the worker still
   sends `ScanWorkerDone`.
4. Implement cancel handling (check between sessions and every 200 entries via
   the sizer's `isCancelled`).
5. Host client: `StorageScanWorkerClient({WorkerLauncher? launcher})` exposing
   `Stream<...> run(StorageScanWorkerStart)`; on spawn failure, fall back to the
   in-process path and log a warning (never fail the scan).
6. Wire: `StorageScanService` uses the worker when `!_fs.isRemote`, else the
   port walk. Progress events from the worker feed the same
   `StorageScanProgress`.
7. Analyze + tests, including the existing remote/mocked tests still passing.

**Acceptance:** on the real 453k-file tree, `flutter run` stays at 60 fps during
a full `重新计算`; the port path remains the remote fallback.

## Task P4 — UI on the Tp design system

**Files**
- Rewrite `client/lib/pages/config/storage_config_section.dart` (shell: header, chips, footer, wiring)
- Create `client/lib/pages/config/storage_category_rows.dart` (the three rows + auto-clean card)
- Rewrite `client/lib/pages/config/storage_dialogs.dart` on `TpDialog` + `TpTextPromptDialog`
- Rewrite `client/lib/pages/config/storage_session_list.dart` on `TpPreferenceRow`/`TpSeparator`
- Modify `client/lib/i18n/storage_{en,zh}.i18n.json` (new keys below) + regenerate
- Tests: `storage_config_section_test.dart` (+ new assertions)

**Component mapping (use these, not Material equivalents)**
| Element | Use |
|---|---|
| Section shell / card | `TpCard.outlined` + `TpSectionHeader` (already) |
| Category row, auto-clean row | `TpPreferenceRow(title:, subtitle:, trailing:, showDividerBelow:)` |
| Buttons | `TpButton(variant: primary / ghost / destructive)` |
| Separators | `TpSeparator` (through `TpPreferenceRow`) |
| Spacing | `context.tpSpacing` (`sm/md/lg/xl`), no numeric padding literals |
| Empty / zero state | `TpEmptyState(title:, message:)` |
| Result banner | `TpStatusBadge` + body text |
| Confirm dialog | `TpDialog` + `TpDialogHeader` + `TpDialogActions` |
| Custom days | `TpTextPromptDialog` (returns `String?`), validate 5–3650 after |
| Chips | `ChoiceChip` stays (5 options) but inside `Wrap` with `tpSpacing` |

New keys: `recalculate`, `cacheReused(count)`, `enumerating(done,total)`,
`scanStageMeasuring(done,total)`, `emptyTitle`, `emptyBody`.

**Steps**
1. Write the new section/rows/lista/dialogs; keep every `AppKeys` and l10n key
   already asserted by tests working.
2. Widget tests: rows render via `TpPreferenceRow` (find by type), `清理` uses
   `TpButton` and is disabled with an empty selection, zero-session state shows
   `TpEmptyState`, confirm dialog is a `TpDialog`, custom-days prompt rejects
   `0` and `9999`.
3. Split so no file exceeds ~350 lines; `flutter analyze`.

**Acceptance:** visually consistent with Settings → Discovery / About; no
hand-rolled padding or Material dialog.

## Task P5 — docs, full verification, live re-check

1. Update `docs/workspace-storage-layout.md` with `ui/storage-scan-cursors.json`.
2. Update the spec: incremental cursor + reuse rule + worker isolate + resume.
3. Run `cd client && dart run tool/run_tests.dart` (full) and
   `flutter analyze --no-fatal-infos --no-fatal-warnings`.
4. Restart the debug app and confirm on the real home plane: full
   `重新计算` smooth, second visit instant, header shows reuse count.

## Global constraints

- Never `flutter test`; always `cd client && dart run tool/run_tests.dart`.
- No `print`; `appLogger` only.
- Paths from `HomeStorage`; no `Directory.current`.
- Never traverse or delete through a symlink.
- `StoragePathRules` gets its tool ids injected from the composition root
  (`AgentCatalogScope.read` / `shell.cliToolRegistry`); no agent-bundle import
  in `services/` (enforced by `test/agent_modularity_test.dart`).
- Worker isolates go through `teampilot_isolate` (`WorkerLauncher`), never
  hand-written `Isolate.spawn`.
- Format + conventional commits.

## Amendment 6 — declare disposable runtime paths per agent

Date: 2026-12-11

Supersedes amendment #1 in `2026-12-11-storage-cleanup.md` ("`StoragePathRules`
now requires the segment immediately before a whitelisted suffix to be a
built-in CLI tool id"). The name whitelist could not tell durable agent state
(`runtime` projects, chat stores, required `package.json` files) from
regenerable output, so deletion is now decided by the owning agent:

- `SessionCleanupCapability` exposes `disposableLogPaths`,
  `disposableCachePaths` and `protectedRuntimePaths`; `StoragePathRules`
  classifies only declared paths (protected first, then cache, then log, then a
  `*.log` fallback). A CLI that registers no capability is never touched.
- `DeclaredSessionCleanupCapability` in `teampilot-agent-api` is the path-only
  implementation for CLIs with no bespoke cleanup work.
- Declared per agent: codebuddy (`logs`, `traces`, `file-history`), claude
  (`file-history`), qoder (`logs`, `file-history`), qoder-cn (`logs`,
  `file-history`, `tmp`), grok (`logs`), codex (`.tmp/plugins`,
  `plugins/cache`, `cache/remote_plugin_catalog`). Cursor keeps its
  junction-removal class and adds the two shared-cache mirrors as
  `disposableCachePaths`. Antigravity, doubao, copilot, gemini, flashskyai and
  opencode register nothing and are left untouched.
- `client/test/agent/storage_cleanup_declarations_test.dart` guards path
  shape, forbidden durable segments, cache-binding agreement and the specific
  declarations above.

