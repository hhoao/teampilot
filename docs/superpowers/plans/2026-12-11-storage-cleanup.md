# Storage Cleanup Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a Settings → Storage page that reports how much space TeamPilot's session data uses and reclaims it by deleting old sessions and clearing disposable CLI logs/caches, with an optional off-by-default weekly auto-clean.

**Architecture:** A new `services/storage_maintenance/` feature owns four pure-ish pieces — a link-safe directory walker, path classification rules, a scanner, and a cleanup runner — all operating through the injected `Filesystem` port so local and SSH home planes share one implementation. A `StorageMaintenanceCubit` orchestrates scan/cleanup; the settings section builds it locally from providers already in the widget tree. Session deletion reuses `SessionRepository.deleteSession` through a narrow `SessionCatalogPort`, so indexes and the sidebar stay consistent.

**Tech Stack:** Flutter, `flutter_bloc` (Cubit), `shared_ui` (`TpCard`, `TpSectionHeader`, `TpTextStyles`), Slang l10n (`client/lib/i18n/*.i18n.json`), `package:test`/`flutter_test`.

Spec: `docs/superpowers/specs/2026-12-11-storage-cleanup-design.md`

## Global Constraints

- Never run `flutter test` directly. Run `cd client && dart run tool/run_tests.dart <paths>`.
- Inner loop is `cd client && flutter analyze <paths>`; do not run the full suite for these tasks.
- All workspace paths come from injected `HomeStorage` / `WorkspaceLayout` — never `Directory.current`.
- Diagnostics go through `appLogger` (`client/lib/utils/logging/logger.dart`); never `print`.
- User-facing strings go through `context.l10n.storage.*`; en and zh files must stay key- and placeholder-identical. Regenerate with `cd client && dart run tool/generate_l10n.dart` (never build_runner).
- File soft limits: page file ~500 lines, cubit ~500, service ~600. Split rather than exceed.
- Never traverse or delete through a symlink. Every path is `lstat`ed before it is descended into or removed.
- Never delete a pinned, running, or open session.
- Session directory removal must go through `SessionRepository.deleteSession`.
- Format changed files with `cd client && dart format <paths>` before committing.
- Conventional commits (`feat:`, `test:`, `docs:`, `fix:`).

---

### Task 1: `LocalFilesystem.lstat` size + `DirectorySizer`

The sizer needs a file's byte size without following links. `Filesystem.lstat` is link-aware but `LocalFilesystem`'s override returns no `size` (`client/lib/services/io/local_filesystem.dart:60`), so measuring a tree currently yields 0 bytes. Fix that first, then build the walker.

**Files:**
- Modify: `client/lib/services/io/local_filesystem.dart:60-73`
- Create: `client/lib/services/storage_maintenance/directory_sizer.dart`
- Test: `client/test/services/io/local_filesystem_test.dart` (append)
- Test: `client/test/services/storage_maintenance/directory_sizer_test.dart`

**Interfaces:**
- Produces: `class TreeMeasure { final int bytes; final int files; final int dirs; const TreeMeasure({required this.bytes, required this.files, required this.dirs}); static const TreeMeasure empty; }`
- Produces: `class DirectorySizer { const DirectorySizer(); Future<TreeMeasure> measure(Filesystem fs, String root, {bool Function()? isCancelled, void Function(TreeMeasure progress)? onProgress, void Function(String relativePath, int bytes)? onFile}); }`

- [ ] **Step 1: Write the failing lstat test**

Append to `client/test/services/io/local_filesystem_test.dart` (inside `main`, after the existing tests):

```dart
  test('lstat reports the byte size of a regular file', () async {
    final path = p.join(root.path, 'sized.txt');
    await fs.writeString(path, 'hello world');

    final stat = await fs.lstat(path);

    expect(stat.kind, FsEntityKind.file);
    expect(stat.size, 11);
    expect(stat.mtime, isNotNull);
  });

  test('lstat reports a symlink as a link with no size', () async {
    final target = p.join(root.path, 'target.txt');
    final link = p.join(root.path, 'link.txt');
    await fs.writeString(target, 'hello');
    await fs.createSymlink(target: target, linkPath: link);

    final stat = await fs.lstat(link);

    expect(stat.kind, FsEntityKind.symlink);
    expect(stat.size, isNull);
  });
```

Add `import 'package:teampilot/services/io/filesystem.dart';` to that file's imports.

- [ ] **Step 2: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/io/local_filesystem_test.dart`
Expected: FAIL — `Expected: 11, Actual: <null>`.

- [ ] **Step 3: Give `lstat` a size for regular files**

Replace the body of `lstat` in `client/lib/services/io/local_filesystem.dart:60-73`:

```dart
  @override
  Future<FsStat> lstat(String path) async {
    // Non-following stat: a symlink-to-directory reports symlink, not the
    // target's directory kind. The size is read only for paths already known
    // to be regular files, so `statSync` cannot follow a link.
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    return switch (type) {
      FileSystemEntityType.directory => const FsStat(
        kind: FsEntityKind.directory,
      ),
      FileSystemEntityType.file => _fileStatOf(path),
      FileSystemEntityType.link => const FsStat(kind: FsEntityKind.symlink),
      _ => const FsStat(kind: FsEntityKind.notFound),
    };
  }

  FsStat _fileStatOf(String path) {
    try {
      final stat = File(path).statSync();
      return FsStat(
        kind: FsEntityKind.file,
        size: stat.size,
        mtime: stat.modified,
      );
    } on FileSystemException {
      return const FsStat(kind: FsEntityKind.file);
    }
  }
```

- [ ] **Step 4: Run it to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/services/io/local_filesystem_test.dart`
Expected: PASS (all tests in the file).

- [ ] **Step 5: Write the failing sizer test**

Create `client/test/services/storage_maintenance/directory_sizer_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/storage_maintenance/directory_sizer.dart';
import 'package:teampilot/services/io/filesystem.dart';

import '../../support/in_memory_filesystem.dart';

void main() {
  const sizer = DirectorySizer();
  late InMemoryFilesystem fs;

  setUp(() => fs = InMemoryFilesystem());

  test('sums file bytes and counts entries', () async {
    await fs.writeString('/s/a.txt', 'aaaa');            // 4
    await fs.writeString('/s/nested/b.txt', 'bbbbbb');   // 6

    final measure = await sizer.measure(fs, '/s');

    expect(measure.bytes, 10);
    expect(measure.files, 2);
    expect(measure.dirs, 1);
  });

  test('does not follow symlinks or count their targets', () async {
    await fs.writeString('/s/real/c.txt', 'cccc');       // 4
    await fs.ensureDir('/shared');
    await fs.writeString('/shared/big.bin', 'x' * 1000);
    await fs.createSymlink(target: '/shared', linkPath: '/s/link');

    final measure = await sizer.measure(fs, '/s');

    expect(measure.bytes, 4);
    expect(measure.files, 1);
  });

  test('reports each file path relative to the root', () async {
    await fs.writeString('/s/runtime/tool/logs/a.log', 'abc');
    final seen = <String, int>{};

    await sizer.measure(fs, '/s', onFile: (path, bytes) => seen[path] = bytes);

    expect(seen, {'runtime/tool/logs/a.log': 3});
  });

  test('stops early when cancelled', () async {
    for (var i = 0; i < 50; i++) {
      await fs.writeString('/s/d$i/f.txt', 'xx');
    }
    var calls = 0;

    final measure = await sizer.measure(
      fs,
      '/s',
      isCancelled: () => ++calls > 3,
    );

    expect(measure.bytes, lessThan(100));
  });

  test('missing root measures zero', () async {
    expect((await sizer.measure(fs, '/nope')).bytes, 0);
  });
}
```

- [ ] **Step 6: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/storage_maintenance/directory_sizer_test.dart`
Expected: FAIL — `directory_sizer.dart` not found.

- [ ] **Step 7: Write the sizer**

Create `client/lib/services/storage_maintenance/directory_sizer.dart`:

```dart
import '../io/filesystem.dart';

/// Byte/entry totals for one directory tree.
class TreeMeasure {
  const TreeMeasure({
    required this.bytes,
    required this.files,
    required this.dirs,
  });

  static const TreeMeasure empty = TreeMeasure(bytes: 0, files: 0, dirs: 0);

  final int bytes;
  final int files;
  final int dirs;
}

/// Measures directory trees over the [Filesystem] port.
///
/// Symlinks are never followed and contribute no bytes: a session runtime tree
/// links skills, plugins and caches into stores shared by every session, so
/// walking a link would double-count and could later delete shared bytes.
class DirectorySizer {
  const DirectorySizer();

  static const int _reportEvery = 200;

  Future<TreeMeasure> measure(
    Filesystem fs,
    String root, {
    bool Function()? isCancelled,
    void Function(TreeMeasure progress)? onProgress,
    void Function(String relativePath, int bytes)? onFile,
  }) async {
    final rootStat = await fs.lstat(root);
    if (rootStat.kind == FsEntityKind.file) {
      final size = rootStat.size ?? 0;
      onFile?.call(fs.pathContext.basename(root), size);
      return TreeMeasure(bytes: size, files: 1, dirs: 0);
    }
    if (rootStat.kind != FsEntityKind.directory) return TreeMeasure.empty;

    var bytes = 0;
    var files = 0;
    var dirs = 0;
    var seen = 0;
    final pending = <String>[root];
    while (pending.isNotEmpty) {
      if (isCancelled?.call() ?? false) break;
      final dir = pending.removeLast();
      final List<FsDirEntry> entries;
      try {
        entries = await fs.listDir(dir);
      } on Object {
        continue;
      }
      for (final entry in entries) {
        final path = fs.pathContext.join(dir, entry.name);
        final stat = await fs.lstat(path);
        switch (stat.kind) {
          case FsEntityKind.directory:
            dirs++;
            pending.add(path);
          case FsEntityKind.file:
            final size = stat.size ?? 0;
            bytes += size;
            files++;
            onFile?.call(fs.pathContext.relative(path, from: root), size);
          case FsEntityKind.symlink:
          case FsEntityKind.notFound:
            break;
        }
        seen++;
        if (seen % _reportEvery == 0) {
          onProgress?.call(TreeMeasure(bytes: bytes, files: files, dirs: dirs));
          // Yield so a large local tree does not starve the frame loop.
          await Future<void>.delayed(Duration.zero);
        }
      }
    }
    final total = TreeMeasure(bytes: bytes, files: files, dirs: dirs);
    onProgress?.call(total);
    return total;
  }
}
```

- [ ] **Step 8: Run it to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/services/storage_maintenance/directory_sizer_test.dart`
Expected: PASS (5 tests).

- [ ] **Step 9: Analyze and commit**

```bash
cd client && flutter analyze lib/services/io/local_filesystem.dart lib/services/storage_maintenance/directory_sizer.dart test/services/storage_maintenance/directory_sizer_test.dart test/services/io/local_filesystem_test.dart
cd /home/hhoa/git/hhoa/teampilot
git add client/lib/services/io/local_filesystem.dart client/lib/services/storage_maintenance/directory_sizer.dart client/test/services/io/local_filesystem_test.dart client/test/services/storage_maintenance/directory_sizer_test.dart
git commit -m "feat(storage): link-safe directory sizer and lstat sizes"
```

---

### Task 2: Models, path rules, session catalog port

**Files:**
- Create: `client/lib/services/storage_maintenance/storage_usage_models.dart`
- Create: `client/lib/services/storage_maintenance/storage_path_rules.dart`
- Create: `client/lib/services/storage_maintenance/session_catalog_port.dart`
- Test: `client/test/services/storage_maintenance/storage_path_rules_test.dart`
- Test: `client/test/services/storage_maintenance/storage_usage_models_test.dart`

**Interfaces:**
- Produces: `enum StorageCategory { oldSessions, runtimeLogs, cliCaches }`
- Produces: `class SessionRef { final String workspaceId, sessionId, title, dir; final int updatedAt; final bool pinned, running; const SessionRef({required ...}); }`
- Produces: `class SessionUsage { final SessionRef ref; final int bytes, logBytes, cacheBytes; const SessionUsage({required this.ref, required this.bytes, required this.logBytes, required this.cacheBytes}); }`
- Produces: `class StorageUsage { final List<SessionUsage> sessions; final int totalBytes, runtimeLogBytes, cliCacheBytes; final bool measurable; final DateTime scannedAt; int get sessionCount; List<SessionUsage> oldSessionCandidates(int cutoffDays, {DateTime? now}); int oldSessionBytes(int cutoffDays, {DateTime? now}); }`
- Produces: `class CleanupFailure { final String path; final String message; const CleanupFailure({required this.path, required this.message}); }`
- Produces: `class CleanupReport { final int releasedBytes, deletedSessions, deletedPaths, skippedBusy; final List<CleanupFailure> failures; const CleanupReport({this.releasedBytes = 0, this.deletedSessions = 0, this.deletedPaths = 0, this.skippedBusy = 0, this.failures = const []}); CleanupReport merge(CleanupReport other); }`
- Produces: `class StoragePathRules { const StoragePathRules(); StorageCategory? classify(String relativePath); }`
- Produces: `abstract interface class SessionCatalogPort { Future<List<Workspace>> loadWorkspaces(); Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId); Future<void> deleteSession(String sessionId); }` (`Workspace` is `client/lib/models/workspace.dart`)
- Produces: `class SessionRepositoryCatalog implements SessionCatalogPort { SessionRepositoryCatalog(SessionRepository repository); }`

- [ ] **Step 1: Write the failing path-rules test**

Create `client/test/services/storage_maintenance/storage_path_rules_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/storage_maintenance/storage_path_rules.dart';
import 'package:teampilot/services/storage_maintenance/storage_usage_models.dart';

void main() {
  const rules = StoragePathRules();

  test('matches log and cache directories at tool depth', () {
    expect(rules.classify('runtime/codex/logs/a.log'),
        StorageCategory.runtimeLogs);
    expect(rules.classify('runtime/codex/traces/1.json'),
        StorageCategory.runtimeLogs);
    expect(rules.classify('runtime/codex/file-history/2'),
        StorageCategory.runtimeLogs);
    expect(rules.classify('runtime/opencode/cache/x'),
        StorageCategory.cliCaches);
    expect(rules.classify('runtime/opencode/node_modules/a/b.js'),
        StorageCategory.cliCaches);
    expect(rules.classify('runtime/codex/.tmp/plugins/x'),
        StorageCategory.cliCaches);
  });

  test('matches the member and shared runtime shapes', () {
    expect(rules.classify('runtime/developer/codex/logs/a.log'),
        StorageCategory.runtimeLogs);
    expect(rules.classify('runtime/_shared/cursor/cache/x'),
        StorageCategory.cliCaches);
  });

  test('matches plugin cache and sqlite sidecar files', () {
    expect(rules.classify('runtime/codex/plugins/cache/mp/a.pptx'),
        StorageCategory.cliCaches);
    expect(rules.classify('runtime/codex/state_5.sqlite-wal'),
        StorageCategory.runtimeLogs);
    expect(rules.classify('runtime/codex/state_5.sqlite-shm'),
        StorageCategory.runtimeLogs);
  });

  test('never matches below three runtime segments', () {
    expect(rules.classify('runtime/codex/skills/s/logs/a.txt'), isNull);
    expect(rules.classify('runtime/codex/plugins/marketplaces/x/cache/a'),
        isNull);
    expect(rules.classify('bus/mail/a.jsonl'), isNull);
    expect(rules.classify('rewind/personal/objects/00/ab'), isNull);
    expect(rules.classify('session.json'), isNull);
  });

  test('handles windows separators', () {
    expect(rules.classify(r'runtime\codex\logs\a.log'),
        StorageCategory.runtimeLogs);
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/storage_maintenance/storage_path_rules_test.dart`
Expected: FAIL — file not found.

- [ ] **Step 3: Write the models**

Create `client/lib/services/storage_maintenance/storage_usage_models.dart`:

```dart
/// The three cleanup groups shown in Settings → Storage.
enum StorageCategory { oldSessions, runtimeLogs, cliCaches }

/// One session directory, without any size measurement.
class SessionRef {
  const SessionRef({
    required this.workspaceId,
    required this.sessionId,
    required this.title,
    required this.updatedAt,
    required this.pinned,
    required this.running,
    required this.dir,
  });

  final String workspaceId;
  final String sessionId;
  final String title;

  /// `session.json` `updatedAt` (falls back to `createdAt`), not the dir mtime.
  final int updatedAt;
  final bool pinned;
  final bool running;

  /// Absolute session directory on the home plane.
  final String dir;
}

/// A [SessionRef] plus the bytes measured under its directory.
class SessionUsage {
  const SessionUsage({
    required this.ref,
    required this.bytes,
    required this.logBytes,
    required this.cacheBytes,
  });

  final SessionRef ref;
  final int bytes;

  /// Bytes matched by [StoragePathRules] as `runtimeLogs`.
  final int logBytes;

  /// Bytes matched by [StoragePathRules] as `cliCaches`.
  final int cacheBytes;
}

/// Result of one full scan.
class StorageUsage {
  const StorageUsage({
    required this.sessions,
    required this.totalBytes,
    required this.runtimeLogBytes,
    required this.cliCacheBytes,
    required this.measurable,
    required this.scannedAt,
  });

  final List<SessionUsage> sessions;
  final int totalBytes;
  final int runtimeLogBytes;
  final int cliCacheBytes;

  /// False on remote planes, where per-file `lstat` is too expensive.
  final bool measurable;
  final DateTime scannedAt;

  int get sessionCount => sessions.length;

  /// Sessions older than [cutoffDays] that may be deleted: never pinned, never
  /// running, never open.
  List<SessionUsage> oldSessionCandidates(int cutoffDays, {DateTime? now}) {
    final cutoff = (now ?? DateTime.now())
        .subtract(Duration(days: cutoffDays))
        .millisecondsSinceEpoch;
    return [
      for (final session in sessions)
        if (!session.ref.pinned &&
            !session.ref.running &&
            session.ref.updatedAt < cutoff)
          session,
    ];
  }

  int oldSessionBytes(int cutoffDays, {DateTime? now}) => oldSessionCandidates(
        cutoffDays,
        now: now,
      ).fold(0, (sum, session) => sum + session.bytes);
}

/// One path (or session directory) that could not be removed.
class CleanupFailure {
  const CleanupFailure({required this.path, required this.message});

  final String path;
  final String message;
}
/// What a cleanup run actually did.
class CleanupReport {
  const CleanupReport({
    this.releasedBytes = 0,
    this.deletedSessions = 0,
    this.deletedPaths = 0,
    this.skippedBusy = 0,
    this.failures = const [],
  });

  final int releasedBytes;
  final int deletedSessions;
  final int deletedPaths;
  final int skippedBusy;
  final List<CleanupFailure> failures;

  CleanupReport merge(CleanupReport other) => CleanupReport(
        releasedBytes: releasedBytes + other.releasedBytes,
        deletedSessions: deletedSessions + other.deletedSessions,
        deletedPaths: deletedPaths + other.deletedPaths,
        skippedBusy: skippedBusy + other.skippedBusy,
        failures: [...failures, ...other.failures],
      );
}
```

Do **not** wrap `failures` in `List.unmodifiable` here: the class has a `const` constructor used as `const CleanupReport()` by the cubit, and a const constructor cannot call it. Treat the list as read-only by convention.

- [ ] **Step 4: Write the path rules**

Create `client/lib/services/storage_maintenance/storage_path_rules.dart`:

```dart
import 'storage_usage_models.dart';

/// Maps a session-relative path to a cleanup category.
///
/// The runtime tree has three shapes — `runtime/{tool}/`,
/// `runtime/{memberId}/{tool}/` and `runtime/_shared/{tool}/` — so a match is
/// `runtime/` plus **at most three** leading segments plus a whitelisted
/// suffix. The depth cap is what keeps `runtime/codex/skills/<name>/logs` (a
/// skill's own asset directory) out of the match set.
class StoragePathRules {
  const StoragePathRules();

  static const Set<String> _logNames = {'logs', 'traces', 'file-history'};
  static const Set<String> _cacheNames = {
    'cache',
    'tmp',
    '.tmp',
    'node_modules',
  };

  StorageCategory? classify(String relativePath) {
    final parts = relativePath.replaceAll('\\', '/').split('/');
    if (parts.length < 3 || parts.first != 'runtime') return null;
    for (var depth = 1; depth <= 3; depth++) {
      final match = _matchAt(parts, depth);
      if (match != null) return match;
    }
    return null;
  }

  StorageCategory? _matchAt(List<String> parts, int at) {
    if (parts.length <= at) return null;
    final name = parts[at];
    if (_logNames.contains(name)) return StorageCategory.runtimeLogs;
    if (_cacheNames.contains(name)) return StorageCategory.cliCaches;
    if (name == 'plugins' &&
        parts.length > at + 1 &&
        parts[at + 1] == 'cache') {
      return StorageCategory.cliCaches;
    }
    if (name.endsWith('.log') ||
        name.endsWith('-wal') ||
        name.endsWith('-shm')) {
      return StorageCategory.runtimeLogs;
    }
    return null;
  }
}
```

- [ ] **Step 5: Run the rules test**

Run: `cd client && dart run tool/run_tests.dart test/services/storage_maintenance/storage_path_rules_test.dart`
Expected: PASS (5 tests).

- [ ] **Step 6: Write the failing models test**

Create `client/test/services/storage_maintenance/storage_usage_models_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/storage_maintenance/storage_usage_models.dart';

SessionUsage _session({
  required String id,
  required int updatedAt,
  bool pinned = false,
  bool running = false,
  int bytes = 100,
}) {
  return SessionUsage(
    ref: SessionRef(
      workspaceId: 'w',
      sessionId: id,
      title: id,
      updatedAt: updatedAt,
      pinned: pinned,
      running: running,
      dir: '/w/$id',
    ),
    bytes: bytes,
    logBytes: 10,
    cacheBytes: 5,
  );
}

void main() {
  final now = DateTime.utc(2026, 12, 11);
  int daysAgo(int days) =>
      now.subtract(Duration(days: days)).millisecondsSinceEpoch;

  test('old session candidates exclude pinned and running', () {
    final usage = StorageUsage(
      sessions: [
        _session(id: 'old', updatedAt: daysAgo(40)),
        _session(id: 'pinned', updatedAt: daysAgo(40), pinned: true),
        _session(id: 'running', updatedAt: daysAgo(40), running: true),
        _session(id: 'new', updatedAt: daysAgo(2)),
      ],
      totalBytes: 400,
      runtimeLogBytes: 40,
      cliCacheBytes: 20,
      measurable: true,
      scannedAt: now,
    );

    expect(
      usage.oldSessionCandidates(30, now: now).map((s) => s.ref.sessionId),
      ['old'],
    );
    expect(usage.oldSessionBytes(30, now: now), 100);
  });

  test('reports merge sums', () {
    final merged = const CleanupReport(releasedBytes: 10, deletedSessions: 1)
        .merge(const CleanupReport(releasedBytes: 5, deletedPaths: 2));

    expect(merged.releasedBytes, 15);
    expect(merged.deletedSessions, 1);
    expect(merged.deletedPaths, 2);
  });
}
```

- [ ] **Step 7: Run it, then write the catalog port**

Run: `cd client && dart run tool/run_tests.dart test/services/storage_maintenance/storage_usage_models_test.dart`
Expected: FAIL — models file not found (until Step 3 exists), then PASS.

Create `client/lib/services/storage_maintenance/session_catalog_port.dart`:

```dart
import '../../models/app_session.dart';
import '../../models/workspace.dart';
import '../../repositories/session_repository.dart';

/// The narrow slice of [SessionRepository] that storage maintenance needs.
///
/// Keeping it narrow lets the scan and cleanup services be tested with a fake
/// catalog instead of a repository wired to a real home plane.
abstract interface class SessionCatalogPort {
  Future<List<Workspace>> loadWorkspaces();

  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId);

  /// Removes the session directory and syncs the manifest / sidebar index.
  Future<void> deleteSession(String sessionId);
}

class SessionRepositoryCatalog implements SessionCatalogPort {
  SessionRepositoryCatalog(this._repository);

  final SessionRepository _repository;

  @override
  Future<List<Workspace>> loadWorkspaces() => _repository.loadWorkspaces();

  @override
  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId) =>
      _repository.loadSessionsForWorkspace(workspaceId);

  @override
  Future<void> deleteSession(String sessionId) =>
      _repository.deleteSession(sessionId);
}
```

- [ ] **Step 8: Analyze and commit**

```bash
cd client && flutter analyze lib/services/storage_maintenance test/services/storage_maintenance
cd /home/hhoa/git/hhoa/teampilot
git add client/lib/services/storage_maintenance client/test/services/storage_maintenance
git commit -m "feat(storage): usage models, path rules, session catalog port"
```

---

### Task 3: `StorageScanService`

**Files:**
- Create: `client/lib/services/storage_maintenance/storage_scan_service.dart`
- Test: `client/test/services/storage_maintenance/storage_scan_service_test.dart`

**Interfaces:**
- Consumes: `DirectorySizer.measure`, `StoragePathRules.classify`, `StorageUsage`, `SessionRef`, `SessionUsage`, `SessionCatalogPort`
- Produces: `class StorageScanProgress { final int done; final int total; final int bytes; const StorageScanProgress({required this.done, required this.total, required this.bytes}); }`
- Produces: `class StorageScanService { StorageScanService({required HomeStorage storage, required SessionCatalogPort catalog, required bool Function(String sessionId) isBusy, DirectorySizer sizer = const DirectorySizer(), StoragePathRules rules = const StoragePathRules()}); Future<List<SessionRef>> listSessions({bool Function()? isCancelled}); Future<StorageUsage> scan({void Function(StorageScanProgress progress)? onProgress, bool Function()? isCancelled}); }`

- [ ] **Step 1: Write the failing test**

Create `client/test/services/storage_maintenance/storage_scan_service_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage_maintenance/session_catalog_port.dart';
import 'package:teampilot/services/storage_maintenance/storage_scan_service.dart';

import '../../support/in_memory_filesystem.dart';

class _FakeCatalog implements SessionCatalogPort {
  _FakeCatalog(this.sessionsByWorkspace);

  final Map<String, List<AppSession>> sessionsByWorkspace;
  final List<String> deleted = [];

  @override
  Future<List<Workspace>> loadWorkspaces() async => [
        for (final id in sessionsByWorkspace.keys)
          Workspace(workspaceId: id, display: id, createdAt: 0),
      ];

  @override
  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId) async =>
      sessionsByWorkspace[workspaceId] ?? const [];

  @override
  Future<void> deleteSession(String sessionId) async => deleted.add(sessionId);
}

/// Claims to be a remote plane; everything else behaves in memory.
class _RemoteFilesystem extends InMemoryFilesystem {
  @override
  bool get isRemote => true;
}

AppSession _appSession({
  required String id,
  required String workspaceId,
  int updatedAt = 1000,
  bool pinned = false,
}) {
  return AppSession(
    sessionId: id,
    workspaceId: workspaceId,
    display: 'Session $id',
    createdAt: updatedAt,
    updatedAt: updatedAt,
    pinned: pinned,
  );
}

void main() {
  const root = '/root';
  late InMemoryFilesystem fs;
  late HomeStorage storage;

  setUp(() async {
    fs = InMemoryFilesystem();
    storage = HomeStorage.forTesting(
      filesystem: fs,
      paths: const AppPaths(root),
    );
    await fs.writeString(
      '$root/workspace/workspaces/w1/sessions/s1/runtime/codex/logs/a.log',
      'aaaa',
    );
    await fs.writeString(
      '$root/workspace/workspaces/w1/sessions/s1/runtime/opencode/cache/x.bin',
      'bb',
    );
    await fs.writeString(
      '$root/workspace/workspaces/w1/sessions/s1/session.json',
      '{}',
    );
    await fs.writeString(
      '$root/workspace/workspaces/w1/sessions/s1/rewind/objects/p',
      'ccccc',
    );
  });

  test('splits session bytes into log and cache categories', () async {
    final catalog = _FakeCatalog({
      'w1': [_appSession(id: 's1', workspaceId: 'w1')],
    });
    final service = StorageScanService(
      storage: storage,
      catalog: catalog,
      isBusy: (_) => false,
    );

    final usage = await service.scan();

    expect(usage.sessionCount, 1);
    expect(usage.measurable, isTrue);
    expect(usage.totalBytes, 4 + 2 + 2 + 5);
    expect(usage.runtimeLogBytes, 4);
    expect(usage.cliCacheBytes, 2);
    expect(usage.sessions.single.ref.dir,
        '$root/workspace/workspaces/w1/sessions/s1');
  });

  test('marks busy sessions and keeps pinned ones out of candidates', () async {
    final catalog = _FakeCatalog({
      'w1': [
        _appSession(id: 's1', workspaceId: 'w1', updatedAt: 10),
        _appSession(id: 's2', workspaceId: 'w1', pinned: true),
      ],
    });
    await fs.writeString(
      '$root/workspace/workspaces/w1/sessions/s2/runtime/a.log',
      'x',
    );
    final service = StorageScanService(
      storage: storage,
      catalog: catalog,
      isBusy: (id) => id == 's1',
    );

    final usage = await service.scan();
    final now = DateTime.fromMillisecondsSinceEpoch(10 * 1000);

    expect(usage.sessions.firstWhere((s) => s.ref.sessionId == 's1').ref.running,
        isTrue);
    expect(usage.oldSessionCandidates(0, now: now), isEmpty);
  });

  test('remote planes report counts without measuring bytes', () async {
    final remoteFs = _RemoteFilesystem();
    await remoteFs.writeString(
      '$root/workspace/workspaces/w1/sessions/s1/runtime/codex/logs/a.log',
      'aaaa',
    );
    final remote = HomeStorage.forTesting(
      filesystem: remoteFs,
      paths: const AppPaths(root),
    );
    final catalog = _FakeCatalog({
      'w1': [_appSession(id: 's1', workspaceId: 'w1')],
    });
    final service = StorageScanService(
      storage: remote,
      catalog: catalog,
      isBusy: (_) => false,
    );

    final usage = await service.scan();

    expect(usage.measurable, isFalse);
    expect(usage.sessionCount, 1);
    expect(usage.totalBytes, 0);
  });

  test('reports progress per session', () async {
    final catalog = _FakeCatalog({
      'w1': [
        _appSession(id: 's1', workspaceId: 'w1'),
        _appSession(id: 's2', workspaceId: 'w1'),
      ],
    });
    final service = StorageScanService(
      storage: storage,
      catalog: catalog,
      isBusy: (_) => false,
    );
    final progress = <int>[];

    await service.scan(onProgress: (p) => progress.add(p.done));

    expect(progress.last, 2);
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/storage_maintenance/storage_scan_service_test.dart`
Expected: FAIL — `storage_scan_service.dart` not found.

- [ ] **Step 3: Write the scan service**

Create `client/lib/services/storage_maintenance/storage_scan_service.dart`:

```dart
import 'dart:async';

import '../../models/app_session.dart';
import '../../models/workspace.dart';
import '../io/filesystem.dart';
import '../storage/home_storage.dart';
import 'directory_sizer.dart';
import 'session_catalog_port.dart';
import 'storage_path_rules.dart';
import 'storage_usage_models.dart';

class StorageScanProgress {
  const StorageScanProgress({
    required this.done,
    required this.total,
    required this.bytes,
  });

  final int done;
  final int total;
  final int bytes;
}

/// Enumerates every session on the home plane and measures its directory.
class StorageScanService {
  StorageScanService({
    required this.storage,
    required this.catalog,
    required this.isBusy,
    this.sizer = const DirectorySizer(),
    this.rules = const StoragePathRules(),
  });

  final HomeStorage storage;
  final SessionCatalogPort catalog;

  /// Running or open in this app instance; such sessions are never touched.
  final bool Function(String sessionId) isBusy;
  final DirectorySizer sizer;
  final StoragePathRules rules;

  Filesystem get _fs => storage.fs;

  Future<List<SessionRef>> listSessions({bool Function()? isCancelled}) async {
    final refs = <SessionRef>[];
    final List<Workspace> workspaces;
    try {
      workspaces = await catalog.loadWorkspaces();
    } on Object {
      return refs;
    }
    for (final workspace in workspaces) {
      if (isCancelled?.call() ?? false) break;
      final workspaceId = workspace.workspaceId.trim();
      if (workspaceId.isEmpty) continue;
      List<AppSession> sessions;
      try {
        sessions = await catalog.loadSessionsForWorkspace(workspaceId);
      } on Object {
        continue;
      }
      for (final session in sessions) {
        final id = session.sessionId.trim();
        if (id.isEmpty) continue;
        refs.add(
          SessionRef(
            workspaceId: workspaceId,
            sessionId: id,
            title: session.display.trim().isEmpty ? id : session.display,
            updatedAt:
                session.updatedAt != 0 ? session.updatedAt : session.createdAt,
            pinned: session.pinned,
            running: isBusy(id),
            dir: storage.context.workspace.sessionDir(workspaceId, id),
          ),
        );
      }
    }
    return refs;
  }

  Future<StorageUsage> scan({
    void Function(StorageScanProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final refs = await listSessions(isCancelled: isCancelled);
    final measurable = !_fs.isRemote;
    final sessions = <SessionUsage>[];
    var totalBytes = 0;
    var logBytes = 0;
    var cacheBytes = 0;
    for (var i = 0; i < refs.length; i++) {
      if (isCancelled?.call() ?? false) break;
      final ref = refs[i];
      var sessionBytes = 0;
      var sessionLog = 0;
      var sessionCache = 0;
      if (measurable) {
        await sizer.measure(
          _fs,
          ref.dir,
          isCancelled: isCancelled,
          onFile: (relativePath, bytes) {
            sessionBytes += bytes;
            switch (rules.classify(relativePath)) {
              case StorageCategory.runtimeLogs:
                sessionLog += bytes;
              case StorageCategory.cliCaches:
                sessionCache += bytes;
              case StorageCategory.oldSessions:
              case null:
                break;
            }
          },
        );
      }
      sessions.add(
        SessionUsage(
          ref: ref,
          bytes: sessionBytes,
          logBytes: sessionLog,
          cacheBytes: sessionCache,
        ),
      );
      totalBytes += sessionBytes;
      logBytes += sessionLog;
      cacheBytes += sessionCache;
      onProgress?.call(
        StorageScanProgress(done: i + 1, total: refs.length, bytes: totalBytes),
      );
    }
    return StorageUsage(
      sessions: sessions,
      totalBytes: totalBytes,
      runtimeLogBytes: logBytes,
      cliCacheBytes: cacheBytes,
      measurable: measurable,
      scannedAt: DateTime.now(),
    );
  }
}
```

- [ ] **Step 4: Run it to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/services/storage_maintenance/storage_scan_service_test.dart`
Expected: PASS (4 tests). If `HomeStorage.forTesting` needs an `AppPaths` const constructor and `const AppPaths(root)` is not const, drop the `const`.

- [ ] **Step 5: Analyze and commit**

```bash
cd client && flutter analyze lib/services/storage_maintenance test/services/storage_maintenance
cd /home/hhoa/git/hhoa/teampilot
git add client/lib/services/storage_maintenance/storage_scan_service.dart client/test/services/storage_maintenance/storage_scan_service_test.dart
git commit -m "feat(storage): scan sessions and split runtime bytes by category"
```

---

### Task 4: `StorageCleanupService`

**Files:**
- Create: `client/lib/services/storage_maintenance/storage_cleanup_service.dart`
- Test: `client/test/services/storage_maintenance/storage_cleanup_service_test.dart`

**Interfaces:**
- Consumes: everything from Task 2 and `DirectorySizer`, `StoragePathRules`
- Produces: `class CleanupProgress { final int done; final int total; const CleanupProgress({required this.done, required this.total}); }`
- Produces: `class StorageCleanupService { StorageCleanupService({required HomeStorage storage, required SessionCatalogPort catalog, required bool Function(String sessionId) isBusy, DirectorySizer sizer = const DirectorySizer(), StoragePathRules rules = const StoragePathRules()}); Future<CleanupReport> deleteSessions(List<SessionUsage> candidates, {void Function(CleanupProgress progress)? onProgress, bool Function()? isCancelled}); Future<CleanupReport> clearDisposable({required Set<StorageCategory> categories, required List<SessionRef> sessions, void Function(CleanupProgress progress)? onProgress, bool Function()? isCancelled}); }`

- [ ] **Step 1: Write the failing test**

Create `client/test/services/storage_maintenance/storage_cleanup_service_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage_maintenance/session_catalog_port.dart';
import 'package:teampilot/services/storage_maintenance/storage_cleanup_service.dart';
import 'package:teampilot/services/storage_maintenance/storage_usage_models.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace.dart';

import '../../support/in_memory_filesystem.dart';

class _FakeCatalog implements SessionCatalogPort {
  _FakeCatalog(this.byWorkspace);

  final Map<String, List<AppSession>> byWorkspace;
  final List<String> deleted = [];
  final Set<String> failOn = {};

  @override
  Future<List<Workspace>> loadWorkspaces() async => const [];

  @override
  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId) async =>
      byWorkspace[workspaceId] ?? const [];

  @override
  Future<void> deleteSession(String sessionId) async {
    if (failOn.contains(sessionId)) throw StateError('boom');
    deleted.add(sessionId);
  }
}

const root = '/root';
const sessionDir = '$root/workspace/workspaces/w1/sessions/s1';

void main() {
  late InMemoryFilesystem fs;
  late HomeStorage storage;

  setUp(() async {
    fs = InMemoryFilesystem();
    storage = HomeStorage.forTesting(
      filesystem: fs,
      paths: const AppPaths(root),
    );
    await fs.writeString('$sessionDir/runtime/codex/logs/a.log', 'aaaa');
    await fs.writeString('$sessionDir/runtime/codex/traces/t.json', 'bb');
    await fs.writeString('$sessionDir/runtime/codex/cache/c.bin', 'ccc');
    await fs.writeString('$sessionDir/runtime/codex/plugins/cache/p.pptx', 'dddd');
    await fs.writeString('$sessionDir/runtime/codex/skills/s/logs/keep.txt', 'e');
    await fs.writeString('$sessionDir/runtime/codex/state.sqlite', 'ff');
    await fs.writeString('$sessionDir/rewind/objects/pack/p', 'ggg');
    await fs.writeString('$sessionDir/session.json', '{}');
  });

  SessionRef ref({bool running = false, bool pinned = false}) => SessionRef(
        workspaceId: 'w1',
        sessionId: 's1',
        title: 'S1',
        updatedAt: 0,
        pinned: pinned,
        running: running,
        dir: sessionDir,
      );

  test('clears only whitelisted log paths and keeps skill assets', () async {
    final service = StorageCleanupService(
      storage: storage,
      catalog: _FakeCatalog(const {}),
      isBusy: (_) => false,
    );

    final report = await service.clearDisposable(
      categories: const {StorageCategory.runtimeLogs},
      sessions: [ref()],
    );

    expect(report.releasedBytes, 4 + 2);
    expect(await fs.stat('$sessionDir/runtime/codex/logs').exists, isFalse);
    expect(await fs.stat('$sessionDir/runtime/codex/traces').exists, isFalse);
    expect(
      await fs.stat('$sessionDir/runtime/codex/skills/s/logs/keep.txt').exists,
      isTrue,
    );
    expect(await fs.stat('$sessionDir/runtime/codex/cache/c.bin').exists, isTrue);
    expect(await fs.stat('$sessionDir/session.json').exists, isTrue);
    expect(await fs.stat('$sessionDir/rewind/objects/pack/p').exists, isTrue);
  });

  test('clears cache copies but keeps the plugins cache target when linked',
      () async {
    await fs.ensureDir('$root/shared/plugins/cache');
    await fs.writeString('$root/shared/plugins/cache/keep.pptx', 'zzzz');
    await fs.createSymlink(
      target: '$root/shared/plugins/cache',
      linkPath: '$sessionDir/runtime/opencode/cache',
    );
    final service = StorageCleanupService(
      storage: storage,
      catalog: _FakeCatalog(const {}),
      isBusy: (_) => false,
    );

    await service.clearDisposable(
      categories: const {StorageCategory.cliCaches},
      sessions: [ref()],
    );

    expect(await fs.stat('$sessionDir/runtime/codex/cache/c.bin').exists,
        isFalse);
    expect(await fs.stat('$sessionDir/runtime/codex/plugins/cache/p.pptx').exists,
        isFalse);
    expect(await fs.stat('$root/shared/plugins/cache/keep.pptx').exists, isTrue);
  });

  test('skips running sessions', () async {
    final service = StorageCleanupService(
      storage: storage,
      catalog: _FakeCatalog(const {}),
      isBusy: (id) => id == 's1',
    );

    final report = await service.clearDisposable(
      categories: const {StorageCategory.runtimeLogs},
      sessions: [ref(running: true)],
    );

    expect(report.skippedBusy, 1);
    expect(report.releasedBytes, 0);
    expect(await fs.stat('$sessionDir/runtime/codex/logs').exists, isTrue);
  });

  test('deletes sessions through the catalog and aggregates failures',
      () async {
    final catalog = _FakeCatalog(const {})..failOn.add('s2');
    final service = StorageCleanupService(
      storage: storage,
      catalog: catalog,
      isBusy: (_) => false,
    );
    final candidates = [
      SessionUsage(ref: ref(), bytes: 100, logBytes: 6, cacheBytes: 7),
      SessionUsage(
        ref: SessionRef(
          workspaceId: 'w1',
          sessionId: 's2',
          title: 'S2',
          updatedAt: 0,
          pinned: false,
          running: false,
          dir: '$root/workspace/workspaces/w1/sessions/s2',
        ),
        bytes: 50,
        logBytes: 0,
        cacheBytes: 0,
      ),
    ];

    final report = await service.deleteSessions(candidates);

    expect(catalog.deleted, ['s1']);
    expect(report.deletedSessions, 1);
    expect(report.releasedBytes, 100);
    expect(report.failures.single.path, contains('s2'));
  });

  test('stops when cancelled', () async {
    final service = StorageCleanupService(
      storage: storage,
      catalog: _FakeCatalog(const {}),
      isBusy: (_) => false,
    );

    final report = await service.clearDisposable(
      categories: const {StorageCategory.runtimeLogs},
      sessions: [ref()],
      isCancelled: () => true,
    );

    expect(report.releasedBytes, 0);
    expect(await fs.stat('$sessionDir/runtime/codex/logs').exists, isTrue);
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/storage_maintenance/storage_cleanup_service_test.dart`
Expected: FAIL — `storage_cleanup_service.dart` not found.

- [ ] **Step 3: Write the cleanup service**

Create `client/lib/services/storage_maintenance/storage_cleanup_service.dart`:

```dart
import '../io/filesystem.dart';
import '../storage/home_storage.dart';
import '../../utils/logging/logger.dart';
import 'directory_sizer.dart';
import 'session_catalog_port.dart';
import 'storage_path_rules.dart';
import 'storage_usage_models.dart';

class CleanupProgress {
  const CleanupProgress({required this.done, required this.total});

  final int done;
  final int total;
}

/// Deletes sessions and disposable CLI state.
///
/// Every removal is `lstat`ed first and never descends through a symlink: the
/// session runtime links skills, plugins and caches into stores shared by every
/// session, so following one would delete shared bytes.
class StorageCleanupService {
  StorageCleanupService({
    required this.storage,
    required this.catalog,
    required this.isBusy,
    this.sizer = const DirectorySizer(),
    this.rules = const StoragePathRules(),
  });

  final HomeStorage storage;
  final SessionCatalogPort catalog;
  final bool Function(String sessionId) isBusy;
  final DirectorySizer sizer;
  final StoragePathRules rules;

  Filesystem get _fs => storage.fs;

  Future<CleanupReport> deleteSessions(
    List<SessionUsage> candidates, {
    void Function(CleanupProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    var releasedBytes = 0;
    var deletedSessions = 0;
    var skippedBusy = 0;
    final failures = <CleanupFailure>[];
    for (var i = 0; i < candidates.length; i++) {
      if (isCancelled?.call() ?? false) break;
      final candidate = candidates[i];
      final sessionId = candidate.ref.sessionId;
      if (isBusy(sessionId)) {
        skippedBusy++;
        onProgress?.call(CleanupProgress(done: i + 1, total: candidates.length));
        continue;
      }
      try {
        await catalog.deleteSession(sessionId);
        releasedBytes += candidate.bytes;
        deletedSessions++;
      } on Object catch (error) {
        failures.add(
          CleanupFailure(path: candidate.ref.dir, message: '$error'),
        );
      }
      onProgress?.call(CleanupProgress(done: i + 1, total: candidates.length));
    }
    return CleanupReport(
      releasedBytes: releasedBytes,
      deletedSessions: deletedSessions,
      skippedBusy: skippedBusy,
      failures: failures,
    );
  }

  Future<CleanupReport> clearDisposable({
    required Set<StorageCategory> categories,
    required List<SessionRef> sessions,
    void Function(CleanupProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    var releasedBytes = 0;
    var deletedPaths = 0;
    var skippedBusy = 0;
    final failures = <CleanupFailure>[];
    for (var i = 0; i < sessions.length; i++) {
      if (isCancelled?.call() ?? false) break;
      final session = sessions[i];
      if (isBusy(session.sessionId)) {
        skippedBusy++;
        onProgress?.call(CleanupProgress(done: i + 1, total: sessions.length));
        continue;
      }
      for (final category in categories) {
        if (category == StorageCategory.oldSessions) continue;
        final targets = await _targets(session.dir, category, isCancelled);
        for (final target in targets) {
          if (isCancelled?.call() ?? false) break;
          try {
            final measure = await sizer.measure(_fs, target);
            await _fs.removeRecursive(target);
            releasedBytes += measure.bytes;
            deletedPaths++;
          } on Object catch (error) {
            failures.add(CleanupFailure(path: target, message: '$error'));
          }
        }
      }
      onProgress?.call(CleanupProgress(done: i + 1, total: sessions.length));
    }
    if (failures.isNotEmpty) {
      appLogger.w('[storage-cleanup] ${failures.length} paths failed');
    }
    return CleanupReport(
      releasedBytes: releasedBytes,
      deletedPaths: deletedPaths,
      skippedBusy: skippedBusy,
      failures: failures,
    );
  }

  /// Topmost paths under `<session>/runtime` that [category] owns. Matching
  /// directories are not descended into, so one delete covers the subtree.
  Future<List<String>> _targets(
    String sessionDir,
    StorageCategory category,
    bool Function()? isCancelled,
  ) async {
    final runtimeDir = _fs.pathContext.join(sessionDir, 'runtime');
    final runtimeStat = await _fs.lstat(runtimeDir);
    if (runtimeStat.kind != FsEntityKind.directory) return const [];
    final targets = <String>[];
    final pending = <String>[runtimeDir];
    while (pending.isNotEmpty) {
      if (isCancelled?.call() ?? false) break;
      final dir = pending.removeLast();
      final List<FsDirEntry> entries;
      try {
        entries = await _fs.listDir(dir);
      } on Object {
        continue;
      }
      for (final entry in entries) {
        final path = _fs.pathContext.join(dir, entry.name);
        final relative = _fs.pathContext.relative(path, from: sessionDir);
        if (rules.classify(relative) == category) {
          targets.add(path);
          continue;
        }
        final stat = await _fs.lstat(path);
        if (stat.kind == FsEntityKind.directory) pending.add(path);
      }
    }
    return targets;
  }
}
```

- [ ] **Step 4: Run it to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/services/storage_maintenance/storage_cleanup_service_test.dart`
Expected: PASS (5 tests).

- [ ] **Step 5: Analyze and commit**

```bash
cd client && flutter analyze lib/services/storage_maintenance test/services/storage_maintenance
cd /home/hhoa/git/hhoa/teampilot
git add client/lib/services/storage_maintenance/storage_cleanup_service.dart client/test/services/storage_maintenance/storage_cleanup_service_test.dart
git commit -m "feat(storage): cleanup runner for old sessions and disposable CLI state"
```

---

### Task 5: Settings store and scheduled auto-clean

**Files:**
- Create: `client/lib/services/storage_maintenance/storage_maintenance_settings_store.dart`
- Create: `client/lib/services/storage_maintenance/storage_auto_clean.dart`
- Modify: `client/lib/services/storage/app_paths.dart` (add the `ui/storage-maintenance.json` path)
- Test: `client/test/services/storage_maintenance/storage_maintenance_settings_store_test.dart`
- Test: `client/test/services/storage_maintenance/storage_auto_clean_test.dart`

**Interfaces:**
- Produces: `class StorageMaintenanceSettings { final bool autoEnabled; final int lastRunAt; final int cutoffDays; const StorageMaintenanceSettings({this.autoEnabled = false, this.lastRunAt = 0, this.cutoffDays = 30}); StorageMaintenanceSettings copyWith({bool? autoEnabled, int? lastRunAt, int? cutoffDays}); Map<String, Object?> toJson(); factory StorageMaintenanceSettings.fromJson(Map<String, Object?> json); }`
- Produces: `class StorageMaintenanceSettingsStore { StorageMaintenanceSettingsStore({required HomeStorage storage, Filesystem? fs, String? pathOverride}); Future<StorageMaintenanceSettings> load(); Future<void> save(StorageMaintenanceSettings settings); }`
- Produces: `Future<CleanupReport?> runScheduledStorageCleanup({required HomeStorage storage, required SessionCatalogPort catalog, required bool Function(String sessionId) isBusy, DateTime Function() now = DateTime.now});`
- Produces: `AppPaths.storageMaintenanceJson` / `AppPaths.storageMaintenanceJsonForTeampilotRoot(String)`

- [ ] **Step 1: Write the failing settings-store test**

Create `client/test/services/storage_maintenance/storage_maintenance_settings_store_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage_maintenance/storage_maintenance_settings_store.dart';

import '../../support/in_memory_filesystem.dart';

void main() {
  late InMemoryFilesystem fs;
  late HomeStorage storage;

  setUp(() {
    fs = InMemoryFilesystem();
    storage = HomeStorage.forTesting(
      filesystem: fs,
      paths: const AppPaths('/root'),
    );
  });

  test('defaults to off with a 30 day cutoff', () async {
    final settings =
        await StorageMaintenanceSettingsStore(storage: storage).load();

    expect(settings.autoEnabled, isFalse);
    expect(settings.cutoffDays, 30);
    expect(settings.lastRunAt, 0);
  });

  test('round-trips through the home plane', () async {
    final store = StorageMaintenanceSettingsStore(storage: storage);
    await store.save(
      const StorageMaintenanceSettings(
        autoEnabled: true,
        lastRunAt: 42,
        cutoffDays: 90,
      ),
    );

    final loaded = await store.load();

    expect(loaded.autoEnabled, isTrue);
    expect(loaded.lastRunAt, 42);
    expect(loaded.cutoffDays, 90);
    expect(
      await fs.stat('/root/ui/storage-maintenance.json').exists,
      isTrue,
    );
  });

  test('corrupt json falls back to defaults', () async {
    await fs.writeString('/root/ui/storage-maintenance.json', 'not json');

    final loaded =
        await StorageMaintenanceSettingsStore(storage: storage).load();

    expect(loaded.autoEnabled, isFalse);
    expect(loaded.cutoffDays, 30);
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/services/storage_maintenance/storage_maintenance_settings_store_test.dart`
Expected: FAIL — file not found.

- [ ] **Step 3: Add the app path**

In `client/lib/services/storage/app_paths.dart`, next to `teamGenerationSettingsJsonForTeampilotRoot` (around line 260) add:

```dart
  static String storageMaintenanceJsonForTeampilotRoot(
    String teampilotRoot,
  ) => _pathUnderTeampilotRoot(
    teampilotRoot,
    'ui/storage-maintenance.json',
  );
```

and next to `String get teamGenerationSettingsJson` (around line 344) add:

```dart
  String get storageMaintenanceJson =>
      storageMaintenanceJsonForTeampilotRoot(basePath);
```

- [ ] **Step 4: Write the settings store**

Create `client/lib/services/storage_maintenance/storage_maintenance_settings_store.dart`:

```dart
import 'dart:convert';

import '../io/filesystem.dart';
import '../storage/home_storage.dart';

class StorageMaintenanceSettings {
  const StorageMaintenanceSettings({
    this.autoEnabled = false,
    this.lastRunAt = 0,
    this.cutoffDays = 30,
  });

  factory StorageMaintenanceSettings.fromJson(Map<String, Object?> json) {
    final cutoff = json['cutoffDays'];
    return StorageMaintenanceSettings(
      autoEnabled: json['autoEnabled'] == true,
      lastRunAt: json['lastRunAt'] is int ? json['lastRunAt']! as int : 0,
      cutoffDays: cutoff is int && cutoff >= 1 && cutoff <= 3650
          ? cutoff
          : 30,
    );
  }

  final bool autoEnabled;
  final int lastRunAt;
  final int cutoffDays;

  StorageMaintenanceSettings copyWith({
    bool? autoEnabled,
    int? lastRunAt,
    int? cutoffDays,
  }) {
    return StorageMaintenanceSettings(
      autoEnabled: autoEnabled ?? this.autoEnabled,
      lastRunAt: lastRunAt ?? this.lastRunAt,
      cutoffDays: cutoffDays ?? this.cutoffDays,
    );
  }

  Map<String, Object?> toJson() => {
        'autoEnabled': autoEnabled,
        'lastRunAt': lastRunAt,
        'cutoffDays': cutoffDays,
      };
}

/// Persists the storage settings on the home plane
/// (`<teampilotRoot>/ui/storage-maintenance.json`).
class StorageMaintenanceSettingsStore {
  StorageMaintenanceSettingsStore({
    required HomeStorage storage,
    Filesystem? fs,
    String? pathOverride,
  }) : _storage = storage,
       _fsOverride = fs,
       _pathOverride = pathOverride;

  final HomeStorage _storage;
  final Filesystem? _fsOverride;
  final String? _pathOverride;

  Filesystem get _fs => _fsOverride ?? _storage.fs;
  String get _path =>
      _pathOverride ?? _storage.paths.storageMaintenanceJson;

  Future<StorageMaintenanceSettings> load() async {
    try {
      final raw = await _fs.readString(_path);
      if (raw == null || raw.trim().isEmpty) {
        return const StorageMaintenanceSettings();
      }
      return StorageMaintenanceSettings.fromJson(
        (jsonDecode(raw) as Map).cast<String, Object?>(),
      );
    } on Object {
      return const StorageMaintenanceSettings();
    }
  }

  Future<void> save(StorageMaintenanceSettings settings) async {
    await _fs.ensureDir(_fs.pathContext.dirname(_path));
    await _fs.atomicWrite(
      _path,
      const JsonEncoder.withIndent('  ').convert(settings.toJson()),
    );
  }
}
```

- [ ] **Step 5: Run the store test**

Run: `cd client && dart run tool/run_tests.dart test/services/storage_maintenance/storage_maintenance_settings_store_test.dart`
Expected: PASS (3 tests).

- [ ] **Step 6: Write the failing auto-clean test**

Create `client/test/services/storage_maintenance/storage_auto_clean_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage_maintenance/session_catalog_port.dart';
import 'package:teampilot/services/storage_maintenance/storage_auto_clean.dart';
import 'package:teampilot/services/storage_maintenance/storage_maintenance_settings_store.dart';

import '../../support/in_memory_filesystem.dart';

class _Catalog implements SessionCatalogPort {
  @override
  Future<List<Workspace>> loadWorkspaces() async => [
        Workspace(workspaceId: 'w1', display: 'w1', createdAt: 0),
      ];

  @override
  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId) async =>
      [
        AppSession(
          sessionId: 's1',
          workspaceId: workspaceId,
          display: 'S1',
          createdAt: 1,
          updatedAt: 1,
        ),
      ];

  @override
  Future<void> deleteSession(String sessionId) async {}
}

const root = '/root';
const logPath = '$root/workspace/workspaces/w1/sessions/s1/runtime/codex/logs/a.log';

void main() {
  late InMemoryFilesystem fs;
  late HomeStorage storage;

  setUp(() async {
    fs = InMemoryFilesystem();
    storage = HomeStorage.forTesting(
      filesystem: fs,
      paths: const AppPaths(root),
    );
    await fs.writeString(logPath, 'aaaa');
  });

  test('does nothing while disabled', () async {
    final report = await runScheduledStorageCleanup(
      storage: storage,
      catalog: _Catalog(),
      isBusy: (_) => false,
    );

    expect(report, isNull);
    expect(await fs.stat(logPath).exists, isTrue);
  });

  test('clears disposable state and records the run time', () async {
    final store = StorageMaintenanceSettingsStore(storage: storage);
    await store.save(const StorageMaintenanceSettings(autoEnabled: true));
    final now = DateTime.utc(2026, 12, 11);

    final report = await runScheduledStorageCleanup(
      storage: storage,
      catalog: _Catalog(),
      isBusy: (_) => false,
      now: () => now,
    );

    expect(report, isNotNull);
    expect(report!.releasedBytes, 4);
    expect(await fs.stat(logPath).exists, isFalse);
    final saved = await store.load();
    expect(saved.lastRunAt, now.millisecondsSinceEpoch);
    expect(saved.autoEnabled, isTrue);
  });

  test('skips while the interval has not elapsed', () async {
    final store = StorageMaintenanceSettingsStore(storage: storage);
    final now = DateTime.utc(2026, 12, 11);
    await store.save(
      StorageMaintenanceSettings(
        autoEnabled: true,
        lastRunAt: now
            .subtract(const Duration(days: 2))
            .millisecondsSinceEpoch,
      ),
    );

    final report = await runScheduledStorageCleanup(
      storage: storage,
      catalog: _Catalog(),
      isBusy: (_) => false,
      now: () => now,
    );

    expect(report, isNull);
    expect(await fs.stat(logPath).exists, isTrue);
  });

  test('never deletes sessions', () async {
    final store = StorageMaintenanceSettingsStore(storage: storage);
    await store.save(const StorageMaintenanceSettings(autoEnabled: true));

    final report = await runScheduledStorageCleanup(
      storage: storage,
      catalog: _Catalog(),
      isBusy: (_) => false,
    );

    expect(report!.deletedSessions, 0);
    expect(await fs.stat('$root/workspace/workspaces/w1/sessions/s1').exists,
        isTrue);
  });
}
```

- [ ] **Step 7: Write the auto-clean function**

Create `client/lib/services/storage_maintenance/storage_auto_clean.dart`:

```dart
import '../../utils/logging/logger.dart';
import '../storage/home_storage.dart';
import 'session_catalog_port.dart';
import 'storage_cleanup_service.dart';
import 'storage_maintenance_settings_store.dart';
import 'storage_scan_service.dart';
import 'storage_usage_models.dart';

/// How often the opt-in auto-clean may run.
const Duration storageAutoCleanInterval = Duration(days: 7);

/// Runs the disposable-only cleanup when the user enabled it and the interval
/// has elapsed. Never deletes a session.
Future<CleanupReport?> runScheduledStorageCleanup({
  required HomeStorage storage,
  required SessionCatalogPort catalog,
  required bool Function(String sessionId) isBusy,
  DateTime Function() now = DateTime.now,
}) async {
  final store = StorageMaintenanceSettingsStore(storage: storage);
  final settings = await store.load();
  if (!settings.autoEnabled) return null;
  final nowMs = now().millisecondsSinceEpoch;
  if (settings.lastRunAt != 0 &&
      nowMs - settings.lastRunAt < storageAutoCleanInterval.inMilliseconds) {
    return null;
  }
  try {
    final sessions = await StorageScanService(
      storage: storage,
      catalog: catalog,
      isBusy: isBusy,
    ).listSessions();
    final report = await StorageCleanupService(
      storage: storage,
      catalog: catalog,
      isBusy: isBusy,
    ).clearDisposable(
      categories: const {
        StorageCategory.runtimeLogs,
        StorageCategory.cliCaches,
      },
      sessions: sessions,
    );
    await store.save(settings.copyWith(lastRunAt: nowMs));
    appLogger.i(
      '[storage-cleanup] auto released=${report.releasedBytes}B '
      'paths=${report.deletedPaths} skipped=${report.skippedBusy} '
      'failed=${report.failures.length}',
    );
    return report;
  } on Object catch (error, stackTrace) {
    appLogger.e(
      '[storage-cleanup] auto failed',
      error: error,
      stackTrace: stackTrace,
    );
    return null;
  }
}
```

- [ ] **Step 8: Run the auto-clean test**

Run: `cd client && dart run tool/run_tests.dart test/services/storage_maintenance/storage_auto_clean_test.dart`
Expected: PASS (4 tests).

- [ ] **Step 9: Analyze and commit**

```bash
cd client && flutter analyze lib/services/storage lib/services/storage_maintenance test/services/storage_maintenance
cd /home/hhoa/git/hhoa/teampilot
git add client/lib/services/storage/app_paths.dart client/lib/services/storage_maintenance client/test/services/storage_maintenance
git commit -m "feat(storage): persist storage settings and run opt-in weekly auto-clean"
```

---

### Task 6: `StorageMaintenanceCubit`

**Files:**
- Create: `client/lib/cubits/storage_maintenance_cubit.dart`
- Test: `client/test/cubits/storage_maintenance_cubit_test.dart`

**Interfaces:**
- Consumes: `StorageScanService`, `StorageCleanupService`, `StorageMaintenanceSettingsStore`, `StorageUsage`, `CleanupReport`
- Produces: `enum StoragePhase { idle, scanning, ready, cleaning, failed }`
- Produces: `class StorageMaintenanceState extends Equatable { final StoragePhase phase; final StorageUsage? usage; final Set<StorageCategory> selected; final int cutoffDays; final StorageScanProgress? scanProgress; final CleanupProgress? cleanupProgress; final CleanupReport? lastReport; final String? error; final bool autoEnabled; final int lastAutoRunAt; final bool expanded; bool get busy; bool get canClean; int categoryBytes(StorageCategory category); int oldSessionCount; }`
- Produces: `class StorageMaintenanceCubit extends Cubit<StorageMaintenanceState> { StorageMaintenanceCubit({required StorageScanService scanService, required StorageCleanupService cleanupService, required StorageMaintenanceSettingsStore settingsStore}); Future<void> load(); Future<void> refresh(); void setCutoffDays(int days); void toggleCategory(StorageCategory category, bool selected); Future<void> setAutoEnabled(bool enabled); void toggleExpanded(); Future<void> runCleanup(); }`

- [ ] **Step 1: Write the failing cubit test**

Create `client/test/cubits/storage_maintenance_cubit_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/storage_maintenance_cubit.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage_maintenance/session_catalog_port.dart';
import 'package:teampilot/services/storage_maintenance/storage_cleanup_service.dart';
import 'package:teampilot/services/storage_maintenance/storage_maintenance_settings_store.dart';
import 'package:teampilot/services/storage_maintenance/storage_scan_service.dart';
import 'package:teampilot/services/storage_maintenance/storage_usage_models.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace.dart';

import '../support/in_memory_filesystem.dart';

class _Catalog implements SessionCatalogPort {
  _Catalog(this.sessions);

  final List<AppSession> sessions;
  final List<String> deleted = [];

  @override
  Future<List<Workspace>> loadWorkspaces() async => [
        Workspace(workspaceId: 'w1', display: 'w1', createdAt: 0),
      ];

  @override
  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId) async =>
      sessions;

  @override
  Future<void> deleteSession(String sessionId) async => deleted.add(sessionId);
}

void main() {
  const root = '/root';
  late InMemoryFilesystem fs;
  late HomeStorage storage;

  setUp(() async {
    fs = InMemoryFilesystem();
    storage = HomeStorage.forTesting(
      filesystem: fs,
      paths: const AppPaths(root),
    );
    await fs.writeString(
      '$root/workspace/workspaces/w1/sessions/old/runtime/codex/logs/a.log',
      'aaaa',
    );
  });

  ({StorageMaintenanceCubit cubit, _Catalog catalog}) build({
    List<AppSession>? sessions,
    bool Function(String id)? isBusy,
  }) {
    final catalog = _Catalog(
      sessions ??
          [
            AppSession(
              sessionId: 'old',
              workspaceId: 'w1',
              display: 'Old',
              createdAt: 0,
              updatedAt: 0,
            ),
          ],
    );
    final busy = isBusy ?? (_) => false;
    return (
      cubit: StorageMaintenanceCubit(
        scanService: StorageScanService(
          storage: storage,
          catalog: catalog,
          isBusy: busy,
        ),
        cleanupService: StorageCleanupService(
          storage: storage,
          catalog: catalog,
          isBusy: busy,
        ),
        settingsStore: StorageMaintenanceSettingsStore(storage: storage),
      ),
      catalog: catalog,
    );
  }

  test('load scans and defaults to disposable categories', () async {
    final built = build();

    await built.cubit.load();

    expect(built.cubit.state.phase, StoragePhase.ready);
    expect(built.cubit.state.usage!.sessionCount, 1);
    expect(built.cubit.state.selected, {
      StorageCategory.runtimeLogs,
      StorageCategory.cliCaches,
    });
    expect(built.cubit.state.cutoffDays, 30);
    expect(built.cubit.state.canClean, isTrue);
  });

  test('changing the cutoff re-filters without rescanning', () async {
    final built = build();
    await built.cubit.load();
    final usage = built.cubit.state.usage;

    built.cubit.setCutoffDays(1);

    expect(built.cubit.state.usage, same(usage));
    expect(built.cubit.state.oldSessionCount, 1);
  });

  test('cleanup deletes selected sessions and clears logs', () async {
    final built = build();
    await built.cubit.load();
    built.cubit.setCutoffDays(1);
    built.cubit.toggleCategory(StorageCategory.oldSessions, true);

    await built.cubit.runCleanup();

    expect(built.catalog.deleted, ['old']);
    expect(built.cubit.state.lastReport!.deletedSessions, 1);
    expect(built.cubit.state.phase, StoragePhase.ready);
  });

  test('auto switch persists to the home plane', () async {
    final built = build();
    await built.cubit.load();

    await built.cubit.setAutoEnabled(true);

    final saved =
        await StorageMaintenanceSettingsStore(storage: storage).load();
    expect(saved.autoEnabled, isTrue);
    expect(built.cubit.state.autoEnabled, isTrue);
  });

  test('empty selection disables cleaning', () async {
    final built = build();
    await built.cubit.load();

    built.cubit.toggleCategory(StorageCategory.runtimeLogs, false);
    built.cubit.toggleCategory(StorageCategory.cliCaches, false);

    expect(built.cubit.state.canClean, isFalse);
  });
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/cubits/storage_maintenance_cubit_test.dart`
Expected: FAIL — cubit file not found.

- [ ] **Step 3: Write the cubit**

Create `client/lib/cubits/storage_maintenance_cubit.dart`:

```dart
import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../services/storage_maintenance/storage_cleanup_service.dart';
import '../services/storage_maintenance/storage_maintenance_settings_store.dart';
import '../services/storage_maintenance/storage_scan_service.dart';
import '../services/storage_maintenance/storage_usage_models.dart';
import '../utils/logging/logger.dart';

enum StoragePhase { idle, scanning, ready, cleaning, failed }

class StorageMaintenanceState extends Equatable {
  const StorageMaintenanceState({
    this.phase = StoragePhase.idle,
    this.usage,
    this.selected = const {
      StorageCategory.runtimeLogs,
      StorageCategory.cliCaches,
    },
    this.cutoffDays = 30,
    this.scanProgress,
    this.cleanupProgress,
    this.lastReport,
    this.error,
    this.autoEnabled = false,
    this.lastAutoRunAt = 0,
    this.expanded = false,
  });

  final StoragePhase phase;
  final StorageUsage? usage;
  final Set<StorageCategory> selected;
  final int cutoffDays;
  final StorageScanProgress? scanProgress;
  final CleanupProgress? cleanupProgress;
  final CleanupReport? lastReport;
  final String? error;
  final bool autoEnabled;
  final int lastAutoRunAt;
  final bool expanded;

  bool get busy => phase == StoragePhase.scanning || phase == StoragePhase.cleaning;

  bool get canClean =>
      !busy && selected.isNotEmpty && (usage?.sessionCount ?? 0) > 0;

  bool get measurable => usage?.measurable ?? true;

  int get oldSessionCount =>
      usage?.oldSessionCandidates(cutoffDays).length ?? 0;

  int categoryBytes(StorageCategory category) {
    final usage = this.usage;
    if (usage == null || !usage.measurable) return 0;
    return switch (category) {
      StorageCategory.oldSessions => usage.oldSessionBytes(cutoffDays),
      StorageCategory.runtimeLogs => usage.runtimeLogBytes,
      StorageCategory.cliCaches => usage.cliCacheBytes,
    };
  }

  StorageMaintenanceState copyWith({
    StoragePhase? phase,
    StorageUsage? usage,
    Set<StorageCategory>? selected,
    int? cutoffDays,
    StorageScanProgress? scanProgress,
    CleanupProgress? cleanupProgress,
    CleanupReport? lastReport,
    String? error,
    bool clearError = false,
    bool? autoEnabled,
    int? lastAutoRunAt,
    bool? expanded,
  }) {
    return StorageMaintenanceState(
      phase: phase ?? this.phase,
      usage: usage ?? this.usage,
      selected: selected ?? this.selected,
      cutoffDays: cutoffDays ?? this.cutoffDays,
      scanProgress: scanProgress ?? this.scanProgress,
      cleanupProgress: cleanupProgress ?? this.cleanupProgress,
      lastReport: lastReport ?? this.lastReport,
      error: clearError ? null : (error ?? this.error),
      autoEnabled: autoEnabled ?? this.autoEnabled,
      lastAutoRunAt: lastAutoRunAt ?? this.lastAutoRunAt,
      expanded: expanded ?? this.expanded,
    );
  }

  @override
  List<Object?> get props => [
        phase,
        usage,
        Object.hashAllUnordered(selected),
        cutoffDays,
        scanProgress,
        cleanupProgress,
        lastReport,
        error,
        autoEnabled,
        lastAutoRunAt,
        expanded,
      ];
}

class StorageMaintenanceCubit extends Cubit<StorageMaintenanceState> {
  StorageMaintenanceCubit({
    required this.scanService,
    required this.cleanupService,
    required this.settingsStore,
  }) : super(const StorageMaintenanceState());

  final StorageScanService scanService;
  final StorageCleanupService cleanupService;
  final StorageMaintenanceSettingsStore settingsStore;

  var _scanToken = 0;

  Future<void> load() async {
    final settings = await settingsStore.load();
    if (isClosed) return;
    emit(
      state.copyWith(
        cutoffDays: settings.cutoffDays,
        autoEnabled: settings.autoEnabled,
        lastAutoRunAt: settings.lastRunAt,
      ),
    );
    await _scan();
  }

  Future<void> refresh() => _scan();

  Future<void> _scan() async {
    final token = ++_scanToken;
    emit(state.copyWith(phase: StoragePhase.scanning));
    try {
      final usage = await scanService.scan(
        isCancelled: () => isClosed || token != _scanToken,
        onProgress: (progress) {
          if (isClosed || token != _scanToken) return;
          if (progress.done % 25 != 0 && progress.done != progress.total) return;
          emit(state.copyWith(scanProgress: progress));
        },
      );
      if (isClosed || token != _scanToken) return;
      emit(
        state.copyWith(
          phase: StoragePhase.ready,
          usage: usage,
          clearError: true,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed || token != _scanToken) return;
      appLogger.e('[storage] scan failed', error: error, stackTrace: stackTrace);
      emit(state.copyWith(phase: StoragePhase.failed, error: '$error'));
    }
  }

  void setCutoffDays(int days) {
    if (days == state.cutoffDays || days < 1) return;
    emit(state.copyWith(cutoffDays: days));
    unawaited(_persist());
  }

  void toggleCategory(StorageCategory category, bool selected) {
    final next = {...state.selected};
    if (selected) {
      next.add(category);
    } else {
      next.remove(category);
    }
    emit(state.copyWith(selected: next));
  }

  void toggleExpanded() => emit(state.copyWith(expanded: !state.expanded));

  Future<void> setAutoEnabled(bool enabled) async {
    emit(state.copyWith(autoEnabled: enabled));
    await _persist();
  }

  Future<void> _persist() {
    return settingsStore.save(
      StorageMaintenanceSettings(
        autoEnabled: state.autoEnabled,
        lastRunAt: state.lastAutoRunAt,
        cutoffDays: state.cutoffDays,
      ),
    );
  }

  Future<void> runCleanup() async {
    final usage = state.usage;
    if (usage == null || !state.canClean) return;
    final selected = state.selected;
    emit(
      state.copyWith(
        phase: StoragePhase.cleaning,
        cleanupProgress: const CleanupProgress(done: 0, total: 0),
      ),
    );
    try {
      var report = const CleanupReport();
      final candidates = selected.contains(StorageCategory.oldSessions)
          ? usage.oldSessionCandidates(state.cutoffDays)
          : const <SessionUsage>[];
      if (candidates.isNotEmpty) {
        report = report.merge(
          await cleanupService.deleteSessions(
            candidates,
            onProgress: _onCleanupProgress,
            isCancelled: () => isClosed,
          ),
        );
      }
      final disposable = selected
          .where((category) => category != StorageCategory.oldSessions)
          .toSet();
      if (disposable.isNotEmpty) {
        final deleted = {for (final c in candidates) c.ref.sessionId};
        final remaining = [
          for (final session in usage.sessions)
            if (!deleted.contains(session.ref.sessionId)) session.ref,
        ];
        report = report.merge(
          await cleanupService.clearDisposable(
            categories: disposable,
            sessions: remaining,
            onProgress: _onCleanupProgress,
            isCancelled: () => isClosed,
          ),
        );
      }
      if (isClosed) return;
      emit(state.copyWith(phase: StoragePhase.ready, lastReport: report));
      await _scan();
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      appLogger.e(
        '[storage] cleanup failed',
        error: error,
        stackTrace: stackTrace,
      );
      emit(state.copyWith(phase: StoragePhase.failed, error: '$error'));
    }
  }

  void _onCleanupProgress(CleanupProgress progress) {
    if (isClosed) return;
    emit(state.copyWith(cleanupProgress: progress));
  }
}
```

- [ ] **Step 4: Run it to verify it passes**

Run: `cd client && dart run tool/run_tests.dart test/cubits/storage_maintenance_cubit_test.dart`
Expected: PASS (5 tests).

- [ ] **Step 5: Analyze and commit**

```bash
cd client && flutter analyze lib/cubits/storage_maintenance_cubit.dart test/cubits/storage_maintenance_cubit_test.dart
cd /home/hhoa/git/hhoa/teampilot
git add client/lib/cubits/storage_maintenance_cubit.dart client/test/cubits/storage_maintenance_cubit_test.dart
git commit -m "feat(storage): storage maintenance cubit"
```

---

### Task 7: Settings UI, l10n, AppKeys

**Files:**
- Create: `client/lib/i18n/storage_en.i18n.json`
- Create: `client/lib/i18n/storage_zh.i18n.json`
- Regenerate: `client/lib/l10n/translations.g.dart`
- Modify: `client/lib/utils/ui/app_keys.dart` (append keys)
- Create: `client/lib/pages/config/storage_config_section.dart`
- Create: `client/lib/pages/config/storage_session_list.dart`
- Create: `client/lib/pages/config/storage_dialogs.dart`
- Test: `client/test/pages/config/storage_config_section_test.dart`

**Interfaces:**
- Consumes: `StorageMaintenanceCubit`, `StorageMaintenanceState`, `StorageUsage`, `SessionUsage`, `formatBytesSize`
- Produces: `class StorageConfigSection extends StatelessWidget { const StorageConfigSection({this.showHeading = true, super.key}); }`
- Produces: `class StorageMaintenanceView extends StatelessWidget { const StorageMaintenanceView({required this.state, required this.showHeading, required this.onToggleCategory, required this.onCutoff, required this.onRefresh, required this.onClean, required this.onAutoChanged, required this.onToggleExpanded, super.key}); }`

- [ ] **Step 1: Write the l10n sources**

Create `client/lib/i18n/storage_en.i18n.json`:

```json
{
  "settingsTitle": "Storage",
  "settingsSubtitle": "What TeamPilot stores on this home plane.",
  "headerTotal": "TeamPilot data uses {size: String} · {sessions: int} sessions",
  "headerTotalRemote": "{sessions: int} sessions",
  "scanning": "Calculating… {done: int}/{total: int}",
  "scanFailed": "Could not measure storage.",
  "remoteNoSizes": "A remote host is not measured byte by byte; only counts are shown.",
  "cutoff7": "Older than 7 days",
  "cutoff30": "Older than 30 days",
  "cutoff90": "Older than 90 days",
  "cutoff365": "Older than 1 year",
  "cutoffMore": "More…",
  "cutoffCustomTitle": "Delete sessions older than",
  "cutoffCustomLabel": "Days (5–3650)",
  "cutoffCustomInvalid": "Enter a whole number of days between 5 and 3650.",
  "categoryOldSessions": "Old sessions",
  "categoryOldSessionsSubtitle": "{count: int} sessions ({cutoff: String})",
  "categoryRuntimeLogs": "Session runtime logs",
  "categoryRuntimeLogsSubtitle": "logs · traces · file-history · *.log · *-wal",
  "categoryCliCaches": "CLI cache copies",
  "categoryCliCachesSubtitle": "cache · tmp · node_modules · plugins/cache",
  "expandSessions": "Show {count: int} sessions",
  "collapseSessions": "Hide session list",
  "sessionLastUsed": "Last used {date: String}",
  "refresh": "Refresh",
  "clean": "Clean",
  "cleaning": "Cleaning… {done: int}/{total: int}",
  "confirmTitle": "Clean storage",
  "confirmSessionsBody": "Delete {sessions: int} sessions and free {size: String}. This cannot be undone.",
  "confirmDisposableBody": "Clear logs and caches to free {size: String}. Session history is kept.",
  "confirmDelete": "Delete",
  "reportReleased": "Freed {size: String}",
  "reportSkippedBusy": "{count: int} running sessions were skipped",
  "reportFailures": "{count: int} items could not be removed",
  "autoTitle": "Automatic cleanup",
  "autoSubtitle": "Every 7 days on startup, clear logs and caches. Never deletes sessions.",
  "autoLastRun": "Last automatic cleanup: {date: String}",
  "autoNever": "Last automatic cleanup: never"
}
```

Create `client/lib/i18n/storage_zh.i18n.json` with the same keys:

```json
{
  "settingsTitle": "存储",
  "settingsSubtitle": "TeamPilot 在该 home plane 上保存的数据。",
  "headerTotal": "TeamPilot 数据占用 {size: String} · {sessions: int} 个会话",
  "headerTotalRemote": "{sessions: int} 个会话",
  "scanning": "正在计算… {done: int}/{total: int}",
  "scanFailed": "无法统计存储占用。",
  "remoteNoSizes": "远程主机不逐文件统计，只显示数量。",
  "cutoff7": "早于 7 天",
  "cutoff30": "早于 30 天",
  "cutoff90": "早于 90 天",
  "cutoff365": "早于 1 年",
  "cutoffMore": "更多…",
  "cutoffCustomTitle": "删除早于以下天数的会话",
  "cutoffCustomLabel": "天数（5–3650）",
  "cutoffCustomInvalid": "请输入 5 到 3650 之间的整数天数。",
  "categoryOldSessions": "旧会话",
  "categoryOldSessionsSubtitle": "{count: int} 个会话（{cutoff: String}）",
  "categoryRuntimeLogs": "会话运行日志",
  "categoryRuntimeLogsSubtitle": "logs · traces · file-history · *.log · *-wal",
  "categoryCliCaches": "CLI 缓存副本",
  "categoryCliCachesSubtitle": "cache · tmp · node_modules · plugins/cache",
  "expandSessions": "查看 {count: int} 个会话",
  "collapseSessions": "收起会话列表",
  "sessionLastUsed": "最后使用 {date: String}",
  "refresh": "刷新",
  "clean": "清理",
  "cleaning": "正在清理… {done: int}/{total: int}",
  "confirmTitle": "清理存储",
  "confirmSessionsBody": "将删除 {sessions: int} 个会话、释放 {size: String}。此操作不可恢复。",
  "confirmDisposableBody": "将清理日志与缓存，释放 {size: String}。会话历史不受影响。",
  "confirmDelete": "删除",
  "reportReleased": "已释放 {size: String}",
  "reportSkippedBusy": "跳过 {count: int} 个运行中的会话",
  "reportFailures": "{count: int} 项删除失败",
  "autoTitle": "自动清理",
  "autoSubtitle": "每 7 天启动时清理日志与缓存，不含会话。",
  "autoLastRun": "上次自动清理：{date: String}",
  "autoNever": "上次自动清理：从未"
}
```

- [ ] **Step 2: Regenerate l10n and confirm parity**

Run: `cd client && dart run tool/generate_l10n.dart`
Expected: exits 0 and reports the storage namespace generated. If it reports a key/placeholder mismatch, fix the JSON and re-run.

- [ ] **Step 3: Add AppKeys**

Append inside `class AppKeys` in `client/lib/utils/ui/app_keys.dart`, before the closing brace:

```dart
  static const configStorageSectionButton = Key(
    'config-storage-section-button',
  );
  static const storageCleanupButton = Key('storage-cleanup-button');
  static const storageRefreshButton = Key('storage-refresh-button');
  static const storageAutoCleanSwitch = Key('storage-auto-clean-switch');
  static const storageConfirmDialog = Key('storage-confirm-dialog');
  static const storageConfirmDeleteButton = Key(
    'storage-confirm-delete-button',
  );
  static const storageSessionListToggle = Key('storage-session-list-toggle');
```

- [ ] **Step 4: Write the dialogs**

Create `client/lib/pages/config/storage_dialogs.dart`:

```dart
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../utils/ui/app_keys.dart';

/// Confirms a cleanup run. Returns true when the user accepted.
Future<bool> showStorageCleanupConfirm(
  BuildContext context, {
  required int sessions,
  required String size,
  required bool includeSessions,
}) async {
  final l10n = context.l10n.storage;
  final accepted = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: AppKeys.storageConfirmDialog,
      title: Text(l10n.confirmTitle),
      content: Text(
        includeSessions
            ? l10n.confirmSessionsBody(sessions: sessions, size: size)
            : l10n.confirmDisposableBody(size: size),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          key: AppKeys.storageConfirmDeleteButton,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.confirmDelete),
        ),
      ],
    ),
  );
  return accepted ?? false;
}

/// Asks for a custom retention in days. Returns null when cancelled.
Future<int?> showStorageCutoffDialog(BuildContext context, int currentDays) {
  final controller = TextEditingController(text: '$currentDays');
  return showDialog<int>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.l10n.storage.cutoffCustomTitle),
      content: TextField(
        controller: controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText: context.l10n.storage.cutoffCustomLabel,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            final days = int.tryParse(controller.text.trim());
            if (days == null || days < 5 || days > 3650) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                SnackBar(
                  content: Text(context.l10n.storage.cutoffCustomInvalid),
                ),
              );
              return;
            }
            Navigator.of(context).pop(days);
          },
          child: Text(context.l10n.ok),
        ),
      ],
    ),
  );
}
```

If `context.l10n.ok` does not exist, use `context.l10n.confirm`; check `client/lib/i18n/app_en.i18n.json` for the available generic actions and pick the existing one.

- [ ] **Step 5: Write the session list widget**

Create `client/lib/pages/config/storage_session_list.dart`:

```dart
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../services/storage_maintenance/storage_usage_models.dart';
import '../../utils/ui/format_bytes.dart';

/// Expanded list of deletable sessions, grouped by workspace.
class StorageSessionList extends StatelessWidget {
  const StorageSessionList({
    required this.sessions,
    required this.measurable,
    super.key,
  });

  final List<SessionUsage> sessions;
  final bool measurable;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    final byWorkspace = <String, List<SessionUsage>>{};
    for (final session in sessions) {
      byWorkspace
          .putIfAbsent(session.ref.workspaceId, () => <SessionUsage>[])
          .add(session);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entry in byWorkspace.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
            child: Text(entry.key, style: styles.smColored(cs.onSurfaceVariant)),
          ),
          for (final session in entry.value)
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 4, 20, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      session.ref.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: styles.smColored(cs.onSurface),
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (measurable)
                    Text(
                      formatBytesSize(session.bytes.toDouble()),
                      style: styles.smColored(cs.onSurfaceVariant),
                    ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
```

Add `import 'package:shared_ui/shared_ui.dart';` for `TpTextStyles`.

- [ ] **Step 6: Write the section**

Create `client/lib/pages/config/storage_config_section.dart`:

```dart
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/chat_cubit.dart';
import '../../cubits/storage_maintenance_cubit.dart';
import '../../cubits/workbench/workbench_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../repositories/session_repository.dart';
import '../../services/storage/home_storage.dart';
import '../../services/storage_maintenance/session_catalog_port.dart';
import '../../services/storage_maintenance/storage_cleanup_service.dart';
import '../../services/storage_maintenance/storage_maintenance_settings_store.dart';
import '../../services/storage_maintenance/storage_scan_service.dart';
import '../../services/storage_maintenance/storage_usage_models.dart';
import '../../utils/ui/app_keys.dart';
import '../../utils/ui/format_bytes.dart';
import 'storage_dialogs.dart';
import 'storage_session_list.dart';

/// Settings → Storage.
class StorageConfigSection extends StatelessWidget {
  const StorageConfigSection({this.showHeading = true, super.key});

  final bool showHeading;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (context) {
        final storage = context.read<HomeStorage>();
        final catalog = SessionRepositoryCatalog(
          context.read<SessionRepository>(),
        );
        final chat = context.read<ChatCubit>();
        final workbench = context.read<WorkbenchCubit>();
        bool isBusy(String sessionId) =>
            chat.isSessionRunning(sessionId) ||
            workbench.openSessionIds().contains(sessionId);
        return StorageMaintenanceCubit(
          scanService: StorageScanService(
            storage: storage,
            catalog: catalog,
            isBusy: isBusy,
          ),
          cleanupService: StorageCleanupService(
            storage: storage,
            catalog: catalog,
            isBusy: isBusy,
          ),
          settingsStore: StorageMaintenanceSettingsStore(storage: storage),
        )..load();
      },
      child: _StorageConfigBody(showHeading: showHeading),
    );
  }
}

class _StorageConfigBody extends StatelessWidget {
  const _StorageConfigBody({required this.showHeading});

  final bool showHeading;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<StorageMaintenanceCubit, StorageMaintenanceState>(
      builder: (context, state) {
        final cubit = context.read<StorageMaintenanceCubit>();
        return StorageMaintenanceView(
          state: state,
          showHeading: showHeading,
          onToggleCategory: cubit.toggleCategory,
          onCutoff: cubit.setCutoffDays,
          onRefresh: cubit.refresh,
          onAutoChanged: cubit.setAutoEnabled,
          onToggleExpanded: cubit.toggleExpanded,
          onClean: () => _confirmAndClean(context, state),
        );
      },
    );
  }

  Future<void> _confirmAndClean(
    BuildContext context,
    StorageMaintenanceState state,
  ) async {
    final cubit = context.read<StorageMaintenanceCubit>();
    final size = state.measurable
        ? formatBytesSize(_selectedBytes(state).toDouble())
        : '—';
    final accepted = await showStorageCleanupConfirm(
      context,
      sessions: state.selected.contains(StorageCategory.oldSessions)
          ? state.oldSessionCount
          : 0,
      size: size,
      includeSessions: state.selected.contains(StorageCategory.oldSessions),
    );
    if (!accepted) return;
    await cubit.runCleanup();
  }

  int _selectedBytes(StorageMaintenanceState state) => state.selected.fold(
        0,
        (sum, category) => sum + state.categoryBytes(category),
      );
}

/// Pure view over [StorageMaintenanceState]; pumped directly by widget tests.
class StorageMaintenanceView extends StatelessWidget {
  const StorageMaintenanceView({
    required this.state,
    required this.showHeading,
    required this.onToggleCategory,
    required this.onCutoff,
    required this.onRefresh,
    required this.onClean,
    required this.onAutoChanged,
    required this.onToggleExpanded,
    super.key,
  });

  final StorageMaintenanceState state;
  final bool showHeading;
  final void Function(StorageCategory category, bool selected) onToggleCategory;
  final ValueChanged<int> onCutoff;
  final VoidCallback onRefresh;
  final VoidCallback onClean;
  final ValueChanged<bool> onAutoChanged;
  final VoidCallback onToggleExpanded;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.storage;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final usage = state.usage;
    final oldSelected = state.selected.contains(StorageCategory.oldSessions);
    final candidates = usage?.oldSessionCandidates(state.cutoffDays) ?? const [];
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpCard.outlined(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showHeading) ...[
                  TpSectionHeader(title: l10n.settingsTitle),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                    child: Text(
                      l10n.settingsSubtitle,
                      style: styles.smMediumColored(cs.onSurfaceVariant),
                    ),
                  ),
                ],
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_headerText(context), style: styles.lgColored(cs.onSurface)),
                      if (state.phase == StoragePhase.scanning &&
                          state.scanProgress != null) ...[
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value: state.scanProgress!.total == 0
                              ? null
                              : state.scanProgress!.done /
                                  state.scanProgress!.total,
                        ),
                      ],
                      if (usage != null && !usage.measurable) ...[
                        const SizedBox(height: 4),
                        Text(
                          l10n.remoteNoSizes,
                          style: styles.smColored(cs.onSurfaceVariant),
                        ),
                      ],
                      if (state.phase == StoragePhase.failed) ...[
                        const SizedBox(height: 4),
                        Text(
                          l10n.scanFailed,
                          style: styles.smColored(cs.error),
                        ),
                      ],
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final days in const [7, 30, 90, 365])
                        ChoiceChip(
                          label: Text(_cutoffLabel(context, days)),
                          selected: state.cutoffDays == days,
                          onSelected: oldSelected ? (_) => onCutoff(days) : null,
                        ),
                      ChoiceChip(
                        label: Text(l10n.cutoffMore),
                        selected: !const [7, 30, 90, 365]
                            .contains(state.cutoffDays),
                        onSelected: oldSelected
                            ? (_) async {
                                final days = await showStorageCutoffDialog(
                                  context,
                                  state.cutoffDays,
                                );
                                if (days != null) onCutoff(days);
                              }
                            : null,
                      ),
                    ],
                  ),
                ),
                _CategoryRow(
                  title: l10n.categoryOldSessions,
                  subtitle: l10n.categoryOldSessionsSubtitle(
                    count: candidates.length,
                    cutoff: _cutoffLabel(context, state.cutoffDays),
                  ),
                  bytes: state.categoryBytes(StorageCategory.oldSessions),
                  measurable: state.measurable,
                  selected: oldSelected,
                  onChanged: (value) =>
                      onToggleCategory(StorageCategory.oldSessions, value),
                  trailing: candidates.isEmpty
                      ? null
                      : TextButton(
                          key: AppKeys.storageSessionListToggle,
                          onPressed: onToggleExpanded,
                          child: Text(
                            state.expanded
                                ? l10n.collapseSessions
                                : l10n.expandSessions(count: candidates.length),
                          ),
                        ),
                ),
                if (state.expanded && candidates.isNotEmpty)
                  StorageSessionList(
                    sessions: candidates,
                    measurable: state.measurable,
                  ),
                _CategoryRow(
                  title: l10n.categoryRuntimeLogs,
                  subtitle: l10n.categoryRuntimeLogsSubtitle,
                  bytes: state.categoryBytes(StorageCategory.runtimeLogs),
                  measurable: state.measurable,
                  selected: state.selected.contains(StorageCategory.runtimeLogs),
                  onChanged: (value) =>
                      onToggleCategory(StorageCategory.runtimeLogs, value),
                ),
                _CategoryRow(
                  title: l10n.categoryCliCaches,
                  subtitle: l10n.categoryCliCachesSubtitle,
                  bytes: state.categoryBytes(StorageCategory.cliCaches),
                  measurable: state.measurable,
                  selected: state.selected.contains(StorageCategory.cliCaches),
                  onChanged: (value) =>
                      onToggleCategory(StorageCategory.cliCaches, value),
                ),
                if (state.lastReport != null) _ReportBanner(report: state.lastReport!),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  child: Row(
                    children: [
                      TextButton(
                        key: AppKeys.storageRefreshButton,
                        onPressed: state.busy ? null : onRefresh,
                        child: Text(l10n.refresh),
                      ),
                      const Spacer(),
                      FilledButton(
                        key: AppKeys.storageCleanupButton,
                        onPressed: state.canClean ? onClean : null,
                        child: Text(
                          state.phase == StoragePhase.cleaning
                              ? l10n.cleaning(
                                  done: state.cleanupProgress?.done ?? 0,
                                  total: state.cleanupProgress?.total ?? 0,
                                )
                              : l10n.clean,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TpCard.outlined(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l10n.autoTitle, style: styles.lgColored(cs.onSurface)),
                        const SizedBox(height: 4),
                        Text(
                          l10n.autoSubtitle,
                          style: styles.smColored(cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          state.lastAutoRunAt == 0
                              ? l10n.autoNever
                              : l10n.autoLastRun(
                                  date: _formatDate(state.lastAutoRunAt),
                                ),
                          style: styles.smColored(cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    key: AppKeys.storageAutoCleanSwitch,
                    value: state.autoEnabled,
                    onChanged: onAutoChanged,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _headerText(BuildContext context) {
    final l10n = context.l10n.storage;
    final usage = state.usage;
    final sessions = usage?.sessionCount ?? 0;
    if (state.phase == StoragePhase.scanning && state.scanProgress != null) {
      return l10n.scanning(
        done: state.scanProgress!.done,
        total: state.scanProgress!.total,
      );
    }
    if (usage == null) return l10n.scanning(done: 0, total: 0);
    if (!usage.measurable) return l10n.headerTotalRemote(sessions: sessions);
    return l10n.headerTotal(
      size: formatBytesSize(usage.totalBytes.toDouble()),
      sessions: sessions,
    );
  }

  String _cutoffLabel(BuildContext context, int days) {
    final l10n = context.l10n.storage;
    return switch (days) {
      7 => l10n.cutoff7,
      30 => l10n.cutoff30,
      90 => l10n.cutoff90,
      365 => l10n.cutoff365,
      _ => '$days d',
    };
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.title,
    required this.subtitle,
    required this.bytes,
    required this.measurable,
    required this.selected,
    required this.onChanged,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final int bytes;
  final bool measurable;
  final bool selected;
  final ValueChanged<bool> onChanged;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 20, 4),
      child: Row(
        children: [
          Checkbox(value: selected, onChanged: (value) => onChanged(value ?? false)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: styles.smMediumColored(cs.onSurface)),
                const SizedBox(height: 2),
                Text(subtitle, style: styles.smColored(cs.onSurfaceVariant)),
              ],
            ),
          ),
          if (trailing != null) trailing!,
          const SizedBox(width: 8),
          Text(
            measurable ? formatBytesSize(bytes.toDouble()) : '—',
            style: styles.smColored(cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _ReportBanner extends StatelessWidget {
  const _ReportBanner({required this.report});

  final CleanupReport report;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.storage;
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.reportReleased(
              size: formatBytesSize(report.releasedBytes.toDouble()),
            ),
            style: styles.smMediumColored(cs.primary),
          ),
          if (report.skippedBusy > 0)
            Text(
              l10n.reportSkippedBusy(count: report.skippedBusy),
              style: styles.smColored(cs.onSurfaceVariant),
            ),
          if (report.failures.isNotEmpty)
            Text(
              l10n.reportFailures(count: report.failures.length),
              style: styles.smColored(cs.error),
            ),
        ],
      ),
    );
  }
}

String _formatDate(int milliseconds) {
  final date = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}
```

Notes for the implementer:
- `Checkbox.onChanged` passes `bool?`; the `?? false` above handles it.
- If `TpTextStyles` lacks `smMediumColored`, use `smColored` — check `shared_ui` before writing.
- `context.l10n.cancel` must exist (it is used by `usage_maintenance_dialog.dart`).

- [ ] **Step 7: Write the widget test**

Create `client/test/pages/config/storage_config_section_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:teampilot/cubits/storage_maintenance_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/pages/config/storage_config_section.dart';
import 'package:teampilot/services/storage_maintenance/storage_usage_models.dart';
import 'package:teampilot/utils/ui/app_keys.dart';

StorageUsage _usage({bool measurable = true, int bytes = 2048}) => StorageUsage(
      sessions: [
        SessionUsage(
          ref: const SessionRef(
            workspaceId: 'w1',
            sessionId: 's1',
            title: 'S1',
            updatedAt: 0,
            pinned: false,
            running: false,
            dir: '/root/w1/s1',
          ),
          bytes: bytes,
          logBytes: 1024,
          cacheBytes: 512,
        ),
      ],
      totalBytes: bytes,
      runtimeLogBytes: 1024,
      cliCacheBytes: 512,
      measurable: measurable,
      scannedAt: DateTime.utc(2026, 12, 11),
    );

Widget _host(StorageMaintenanceState state, {
  void Function(StorageCategory, bool)? onToggle,
  VoidCallback? onClean,
}) {
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    home: Scaffold(
      body: StorageMaintenanceView(
        state: state,
        showHeading: true,
        onToggleCategory: onToggle ?? (_, __) {},
        onCutoff: (_) {},
        onRefresh: () {},
        onClean: onClean ?? () {},
        onAutoChanged: (_) {},
        onToggleExpanded: () {},
      ),
    ),
  );
}

void main() {
  testWidgets('shows the total and per-category sizes', (tester) async {
    await tester.pumpWidget(_host(StorageMaintenanceState(
      phase: StoragePhase.ready,
      usage: _usage(),
    )));

    expect(find.textContaining('2.0 KB'), findsWidgets);
    expect(find.byKey(AppKeys.storageCleanupButton), findsOneWidget);
  });

  testWidgets('disables the clean button with an empty selection',
      (tester) async {
    await tester.pumpWidget(_host(StorageMaintenanceState(
      phase: StoragePhase.ready,
      usage: _usage(),
      selected: const {},
    )));

    final button = tester.widget<FilledButton>(
      find.byKey(AppKeys.storageCleanupButton),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('disables the cutoff chips while old sessions are unchecked',
      (tester) async {
    await tester.pumpWidget(_host(StorageMaintenanceState(
      phase: StoragePhase.ready,
      usage: _usage(),
      selected: const {StorageCategory.runtimeLogs},
    )));

    final chip = tester.widget<ChoiceChip>(find.byType(ChoiceChip).first);
    expect(chip.onSelected, isNull);
  });

  testWidgets('shows a dash instead of bytes on remote planes',
      (tester) async {
    await tester.pumpWidget(_host(StorageMaintenanceState(
      phase: StoragePhase.ready,
      usage: _usage(measurable: false),
    )));

    expect(find.text('—'), findsWidgets);
  });

  testWidgets('clean button invokes the callback', (tester) async {
    var cleaned = false;
    await tester.pumpWidget(_host(
      StorageMaintenanceState(phase: StoragePhase.ready, usage: _usage()),
      onClean: () => cleaned = true,
    ));

    await tester.tap(find.byKey(AppKeys.storageCleanupButton));
    await tester.pump();

    expect(cleaned, isTrue);
  });
}
```

- [ ] **Step 8: Run the widget test**

Run: `cd client && dart run tool/run_tests.dart test/pages/config/storage_config_section_test.dart`
Expected: PASS (5 tests). Fix any missing `shared_ui` style helper the analyzer reports.

- [ ] **Step 9: Analyze and commit**

```bash
cd client && flutter analyze lib/pages/config/storage_config_section.dart lib/pages/config/storage_session_list.dart lib/pages/config/storage_dialogs.dart lib/i18n lib/utils/ui/app_keys.dart test/pages/config/storage_config_section_test.dart
cd /home/hhoa/git/hhoa/teampilot
git add client/lib/i18n/storage_en.i18n.json client/lib/i18n/storage_zh.i18n.json client/lib/l10n/translations.g.dart client/lib/utils/ui/app_keys.dart client/lib/pages/config/storage_config_section.dart client/lib/pages/config/storage_session_list.dart client/lib/pages/config/storage_dialogs.dart client/test/pages/config/storage_config_section_test.dart
git commit -m "feat(storage): storage settings section, dialogs and l10n"
```

---

### Task 8: Wiring, docs, verification

**Files:**
- Modify: `client/lib/cubits/config_cubit.dart:6-32` (enum + route segment + title)
- Modify: `client/lib/pages/config/config_workspace.dart` (hub entry + switch)
- Modify: `client/lib/router/app_router.dart` (route)
- Modify: `client/lib/cubits/workbench/workbench_cubit.dart` (add `openSessionIds`)
- Modify: `client/lib/app/team_pilot_bootstrap.dart:231` (auto-clean call)
- Modify: `docs/workspace-storage-layout.md` (new `ui/` file)
- Modify: `docs/ARCHITECTURE.md` (where-to-change row)

**Interfaces:**
- Consumes: `StorageConfigSection`, `runScheduledStorageCleanup`, `SessionRepositoryCatalog`
- Produces: `ConfigSection.storage`; `WorkbenchCubit.openSessionIds() → Set<String>`

- [ ] **Step 1: Add the config section enum value**

In `client/lib/cubits/config_cubit.dart`, add `storage` to `enum ConfigSection` after `discovery`, and add the title case:

```dart
    ConfigSection.storage => 'Config / Storage',
```

`routeSegment` already falls back to `name`, so it resolves to `storage`.

- [ ] **Step 2: Register the route and the hub entry**

In `client/lib/router/app_router.dart`, next to the `logs` route (line ~366), add:

```dart
              GoRoute(
                path: 'storage',
                builder: (context, state) => const ConfigWorkspace(
                  section: ConfigSection.storage,
                ),
              ),
```

Match the surrounding `GoRoute` shape exactly (some routes wrap in a shell builder — copy the `logs` entry's structure).

In `client/lib/pages/config/config_workspace.dart`, add to `ConfigSettingsHubPage.entries` before the about entry:

```dart
        WorkspaceHubEntry(
          key: AppKeys.configStorageSectionButton,
          title: l10n.storage.settingsTitle,
          icon: Icons.storage_outlined,
          onTap: throttledTap('config_hub_storage', () {
            context.read<ConfigCubit>().selectSection(ConfigSection.storage);
            context.push('/config/storage');
          }),
        ),
```

and to the `switch (currentSection)` in `ConfigWorkspace.build`:

```dart
        ConfigSection.storage => StorageConfigSection(showHeading: showHeading),
```

with `import 'storage_config_section.dart';` added to that file's imports.

- [ ] **Step 3: Add `openSessionIds` to the workbench cubit**

In `client/lib/cubits/workbench/workbench_cubit.dart`, add near `mergedCenterStrip`:

```dart
  /// Every session id that currently has a tab, in any workspace.
  Set<String> openSessionIds() {
    final ids = <String>{};
    for (final workspaceId in state.byWorkspace.keys) {
      for (final strip in [
        mergedCenterStrip(workspaceId),
        mergedFloatingStrip(workspaceId),
      ]) {
        for (final tab in strip.order) {
          if (tab.kind == WorkbenchTabKind.session && tab.id.isNotEmpty) {
            ids.add(tab.id);
          }
        }
      }
    }
    return ids;
  }
```

- [ ] **Step 4: Wire the scheduled auto-clean**

In `client/lib/app/team_pilot_bootstrap.dart`, after `unawaited(shell.warmStartupCaches());` (line ~231), add:

```dart
      unawaited(
        runScheduledStorageCleanup(
          storage: shell.homeStorage,
          catalog: SessionRepositoryCatalog(shell.sessionRepo),
          isBusy: (sessionId) =>
              shell.chatCubit.isSessionRunning(sessionId) ||
              shell.workbenchCubit.openSessionIds().contains(sessionId),
        ),
      );
```

with imports:

```dart
import '../services/storage_maintenance/session_catalog_port.dart';
import '../services/storage_maintenance/storage_auto_clean.dart';
```

- [ ] **Step 5: Verify the wiring compiles and the new tests still pass**

Run:

```bash
cd client && flutter analyze lib/cubits/config_cubit.dart lib/cubits/workbench/workbench_cubit.dart lib/pages/config lib/router/app_router.dart lib/app/team_pilot_bootstrap.dart
cd client && dart run tool/run_tests.dart test/services/storage_maintenance test/cubits/storage_maintenance_cubit_test.dart test/pages/config/storage_config_section_test.dart
```

Expected: analyzer clean; all tests pass.

- [ ] **Step 6: Document the new file**

In `docs/workspace-storage-layout.md`, under the top-level `ui/` entry in the directory tree, note the new file. Add after the `ui/` line:

```
  ui/storage-maintenance.json    # Settings → Storage: auto-clean switch, last run, cutoff days
```

- [ ] **Step 7: Add the where-to-change row**

In `docs/ARCHITECTURE.md`, in the "Where to change code" table, add after the credential vault row:

```
| Storage cleanup (session data / caches) | `services/storage_maintenance/` — `StorageScanService` (measure), `StorageCleanupService` (delete), `storage_path_rules.dart` (what counts as disposable) |
```

- [ ] **Step 8: Commit**

```bash
cd /home/hhoa/git/hhoa/teampilot
git add client/lib/cubits/config_cubit.dart client/lib/cubits/workbench/workbench_cubit.dart client/lib/pages/config/config_workspace.dart client/lib/router/app_router.dart client/lib/app/team_pilot_bootstrap.dart docs/workspace-storage-layout.md docs/ARCHITECTURE.md
git commit -m "feat(storage): wire storage settings section and weekly auto-clean"
```

- [ ] **Step 9: Manual smoke test on the real home plane**

This is the only step that touches real data. Do it with the app running, on a machine whose home plane holds the 46 GB tree:

1. Open Settings → Storage. Expect `正在计算…` then a total near 46 GB and 1869 sessions.
2. Leave the default selection (logs + caches) and press 清理. Expect the confirm dialog to say logs/caches only, then a `已释放 …` banner.
3. Re-open the page and confirm the total dropped by roughly the reported amount.
4. Switch the cutoff to `早于 1 年` and confirm the 旧会话 count shrinks; do **not** run it unless intended.
5. Toggle 自动清理 on, then check `<teampilotRoot>/ui/storage-maintenance.json` contains `"autoEnabled": true`.

---

## Self-Review

- Spec §UX → Task 7 (header, chips, checklist, footer, auto card, confirm dialog, report banner).
- Spec §Categories/path rules → Task 2 (`StoragePathRules`, depth cap 1–3, plugin cache, `-wal`/`-shm`).
- Spec §Safety rules → Task 1 (no symlink traversal), Task 4 (`lstat` before delete, repository deletion, per-item failure aggregation), Task 3/6 (`isBusy` skip, re-checked in Task 4).
- Spec §Scanning → Task 3 (one walk per session, `updatedAt` from `session.json`, progress, remote `measurable: false`).
- Spec §Cleanup → Task 4 (sessions first, then disposable, cancellation, released bytes).
- Spec §Auto-clean → Task 5 (home-plane settings, 7-day interval, never deletes sessions) + Task 8 (bootstrap call).
- Spec §Code layout → Tasks 1–7 create exactly the listed files.
- Spec §Testing → one test file per unit plus the widget test; all listed cases appear in Tasks 1–7.
- Non-goals are untouched: no free-space probe, no `git gc`, no global cache deletion, no per-CLI DB deletion.

---

## Amendments after review

Applied during the final whole-branch review; the tasks above predate them.

1. `StoragePathRules` now requires the segment immediately before a whitelisted
   suffix to be a built-in CLI tool id (`builtInAgentIds`, injectable). Without
   that gate, a tool-level directory named `logs`/`cache`/`tmp` would be
   classified as disposable (`runtime/codex/skills/logs`).
2. `*-wal` / `*-shm` are no longer deleted. Removing a kept session's WAL can
   roll back uncheckpointed turns, contradicting "session history is kept".
3. `clearDisposable` does not measure targets on remote planes (released bytes
   are reported as 0 there; `deletedPaths` still counts).
4. The confirm-dialog estimate moved to `StorageMaintenanceState.selectedBytes`
   and only counts a candidate's whole size when 旧会话 is selected — otherwise
   its logs/caches are double-counted.
5. The section is registered on the desktop settings nav panel and dialog as
   well as the Android hub page, and `WorkbenchCubit.openSessionIds()` is the
   single open-session check used by both the page and the boot hook.
