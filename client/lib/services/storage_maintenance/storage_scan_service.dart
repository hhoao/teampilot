import 'dart:async';

import '../../models/app_session.dart';
import '../../models/workspace.dart';
import '../../utils/logging/logger.dart';
import '../io/filesystem.dart';
import '../storage/home_storage.dart';
import 'directory_sizer.dart';
import 'session_catalog_port.dart';
import 'storage_path_rules.dart';
import 'storage_scan_cursor.dart';
import 'storage_scan_cursor_store.dart';
import 'storage_scan_worker.dart';
import 'storage_scan_worker_client.dart';
import 'storage_usage_models.dart';

/// Enumerates every session on the home plane and measures its directory.
class StorageScanService {
  StorageScanService({
    required this.storage,
    required this.catalog,
    required this.isBusy,
    this.sizer = const DirectorySizer(),
    required this.rules,
    this.cursorStore,
    this.workerClient,
    this.clock = DateTime.now,
  });

  final HomeStorage storage;
  final SessionCatalogPort catalog;

  /// Running or open in this app instance; such sessions are never touched.
  final bool Function(String sessionId) isBusy;
  final DirectorySizer sizer;
  final StoragePathRules rules;

  /// Persisted per-session sizes; null disables incremental scanning.
  final StorageScanCursorStore? cursorStore;

  /// Runs the local-plane walk on a worker isolate. Null (tests, remote
  /// planes) keeps the in-process port walk.
  final StorageScanWorkerClient? workerClient;

  /// Injectable wall clock for the reuse window and `scannedAt`.
  final DateTime Function() clock;

  /// Flush measured cursors in batches so a kill loses at most this many.
  static const int _cursorFlushEvery = 25;

  /// A session that takes longer than this is logged so a slow walk is easy
  /// to spot in the log without profiling.
  static const int _slowSessionMs = 2000;

  /// Cached sizes are trusted for this long even for an active session.
  ///
  /// An active session's log files grow without changing the directory mtime,
  /// so the idle rule alone would re-measure it on every page open. Within
  /// this window we accept a slightly stale byte count instead of re-walking
  /// hundreds of thousands of files; cleanup never uses cached numbers, only
  /// the display does.
  static const Duration _freshReuseWindow = Duration(minutes: 10);

  Filesystem get _fs => storage.fs;

  /// The single place cache correctness is decided.
  ///
  /// A cursor is reusable when the session metadata and both directory mtimes
  /// are unchanged and either the session has been idle for
  /// [storageScanCursorFreshWindow], or the cursor is at most
  /// [_freshReuseWindow] old. The second path keeps re-opens of the storage
  /// page cheap for the handful of active sessions.
  bool _reusable(
    StorageScanCursor? cursor,
    SessionRef ref,
    DateTime now, {
    required int runtimeMtime,
    required int rewindMtime,
  }) {
    if (cursor == null) return false;
    if (cursor.sessionUpdatedAt != ref.updatedAt) return false;
    if (cursor.runtimeMtimeMs != runtimeMtime) return false;
    if (cursor.rewindMtimeMs != rewindMtime) return false;
    final idleCutoff = now
        .subtract(storageScanCursorFreshWindow)
        .millisecondsSinceEpoch;
    if (ref.updatedAt < idleCutoff) return true;
    final ageMs = now.millisecondsSinceEpoch - cursor.scannedAtMs;
    return ageMs <= _freshReuseWindow.inMilliseconds;
  }

  Future<List<SessionRef>> listSessions({
    bool Function()? isCancelled,
    void Function(int done, int total)? onWorkspace,
  }) async {
    final refs = <SessionRef>[];
    final List<Workspace> workspaces;
    try {
      workspaces = await catalog.loadWorkspaces();
    } on Object {
      return refs;
    }
    onWorkspace?.call(0, workspaces.length);
    for (var i = 0; i < workspaces.length; i++) {
      final workspace = workspaces[i];
      if (isCancelled?.call() ?? false) break;
      final workspaceId = workspace.workspaceId.trim();
      if (workspaceId.isEmpty) {
        onWorkspace?.call(i + 1, workspaces.length);
        continue;
      }
      List<AppSession> sessions;
      try {
        sessions = await catalog.loadSessionsForWorkspace(workspaceId);
      } on Object {
        onWorkspace?.call(i + 1, workspaces.length);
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
            updatedAt: session.updatedAt != 0
                ? session.updatedAt
                : session.createdAt,
            pinned: session.pinned,
            running: isBusy(id),
            dir: storage.context.workspace.sessionDir(workspaceId, id),
          ),
        );
      }
      onWorkspace?.call(i + 1, workspaces.length);
    }
    return refs;
  }

  Future<StorageUsage> scan({
    void Function(StorageScanProgress progress)? onProgress,
    bool Function()? isCancelled,
    bool force = false,
  }) async {
    final now = clock();
    final stopwatch = Stopwatch()..start();
    var totalSessions = 0;
    var enumMs = 0;
    var finalStage = 'enumerating';
    StorageUsage? result;
    try {
      final refs = await listSessions(
        isCancelled: isCancelled,
        onWorkspace: (done, total) => onProgress?.call(
          StorageScanProgress(
            stage: StorageScanStage.enumerating,
            done: done,
            total: total,
            bytes: 0,
          ),
        ),
      );
      totalSessions = refs.length;
      enumMs = stopwatch.elapsedMilliseconds;
      final measurable = !_fs.isRemote;
      final cursors = (!force && measurable && cursorStore != null)
          ? await cursorStore!.readAll()
          : const <String, StorageScanCursor>{};
      // Leave the enumerating stage as soon as the session count is known, so
      // the header switches from an indeterminate bar to 0/N before the first
      // (possibly slow) session is measured.
      if (refs.isNotEmpty) {
        onProgress?.call(
          StorageScanProgress(
            stage: StorageScanStage.measuring,
            done: 0,
            total: refs.length,
            bytes: 0,
          ),
        );
        finalStage = 'measuring';
      }
      if (measurable && workerClient != null && refs.isNotEmpty) {
        try {
          result = await _scanWithWorker(
            refs,
            cursors: cursors,
            force: force,
            now: now,
            onProgress: onProgress,
            isCancelled: isCancelled,
          );
        } on Object catch (error, stackTrace) {
          appLogger.w(
            '[storage] scan worker failed; falling back to in-process walk',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
      result ??= await _scanWithPort(
        refs,
        cursors: cursors,
        force: force,
        measurable: measurable,
        now: now,
        onProgress: onProgress,
        isCancelled: isCancelled,
      );
      if (isCancelled?.call() ?? false) finalStage = 'cancelled';
      return result;
    } on Object {
      finalStage = 'failed';
      rethrow;
    } finally {
      stopwatch.stop();
      final usage = result;
      final cached = usage?.cacheHits ?? 0;
      final measured = usage == null ? 0 : usage.sessionCount - cached;
      appLogger.i(
        '[storage-scan] sessions=$totalSessions measured=$measured '
        'cached=$cached enum=${enumMs}ms '
        'measure=${stopwatch.elapsedMilliseconds - enumMs}ms '
        'total=${stopwatch.elapsedMilliseconds}ms '
        'bytes=${usage?.totalBytes ?? 0} stage=$finalStage',
      );
    }
  }

  Future<StorageUsage> _scanWithPort(
    List<SessionRef> refs, {
    required Map<String, StorageScanCursor> cursors,
    required bool force,
    required bool measurable,
    required DateTime now,
    required void Function(StorageScanProgress progress)? onProgress,
    required bool Function()? isCancelled,
  }) async {
    final sessions = List<SessionUsage?>.filled(refs.length, null);
    final pending = <String, StorageScanCursor>{};
    var totalBytes = 0;
    var logBytes = 0;
    var cacheBytes = 0;
    var cacheHits = 0;
    var done = 0;
    var measuredSinceFlush = 0;
    var completed = true;

    Future<void> flush() async {
      if (pending.isEmpty) return;
      final batch = Map<String, StorageScanCursor>.of(pending);
      pending.clear();
      await cursorStore?.saveBatch(batch);
    }

    void record(
      _ScanPlan entry,
      SessionUsage usage, {
      required bool fromCache,
    }) {
      sessions[entry.index] = usage;
      totalBytes += usage.bytes;
      logBytes += usage.logBytes;
      cacheBytes += usage.cacheBytes;
      done++;
      onProgress?.call(
        StorageScanProgress(
          stage: StorageScanStage.measuring,
          done: done,
          total: refs.length,
          bytes: totalBytes,
          fromCache: fromCache,
        ),
      );
    }

    // Decide reuse for every session before walking, so the cached majority is
    // reported first and `done` moves immediately instead of sitting at 0
    // while the slow active sessions are measured.
    final plan = <_ScanPlan>[];
    for (var i = 0; i < refs.length; i++) {
      if (isCancelled?.call() ?? false) {
        completed = false;
        break;
      }
      final ref = refs[i];
      var runtimeMtime = 0;
      var rewindMtime = 0;
      StorageScanCursor? cursor;
      if (measurable) {
        runtimeMtime = await _mtimeMs(ref, 'runtime');
        rewindMtime = await _mtimeMs(ref, 'rewind');
        cursor = force ? null : cursors[StorageScanCursor.keyFor(ref)];
      }
      plan.add(
        _ScanPlan(
          ref: ref,
          index: i,
          cursor: cursor,
          runtimeMtimeMs: runtimeMtime,
          rewindMtimeMs: rewindMtime,
          reusable:
              measurable &&
              _reusable(
                cursor,
                ref,
                now,
                runtimeMtime: runtimeMtime,
                rewindMtime: rewindMtime,
              ),
        ),
      );
    }

    for (final entry in plan) {
      if (!entry.reusable) continue;
      if (isCancelled?.call() ?? false) {
        completed = false;
        break;
      }
      final cached = entry.cursor!;
      cacheHits++;
      record(
        entry,
        SessionUsage(
          ref: entry.ref,
          bytes: cached.bytes,
          logBytes: cached.logBytes,
          cacheBytes: cached.cacheBytes,
        ),
        fromCache: true,
      );
    }

    if (completed) {
      for (final entry in plan) {
        if (entry.reusable) continue;
        if (isCancelled?.call() ?? false) {
          completed = false;
          break;
        }
        final ref = entry.ref;
        var sessionBytes = 0;
        var sessionLog = 0;
        var sessionCache = 0;
        if (measurable) {
          final sessionTimer = Stopwatch()..start();
          await sizer.measure(
            _fs,
            ref.dir,
            isCancelled: isCancelled,
            onProgress: (measure) => onProgress?.call(
              StorageScanProgress(
                stage: StorageScanStage.measuring,
                done: done + 1,
                total: refs.length,
                bytes: totalBytes + measure.bytes,
              ),
            ),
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
          sessionTimer.stop();
          if (sessionTimer.elapsedMilliseconds > _slowSessionMs) {
            appLogger.i(
              '[storage-scan] slow session=${ref.workspaceId}/${ref.sessionId} '
              'elapsed=${sessionTimer.elapsedMilliseconds}ms '
              'bytes=$sessionBytes',
            );
          }
          // A cancelled walk returns a partial total; caching it would make
          // the next scan believe those bytes are complete.
          if (isCancelled?.call() ?? false) {
            completed = false;
          } else {
            pending[StorageScanCursor.keyFor(ref)] = StorageScanCursor(
              bytes: sessionBytes,
              logBytes: sessionLog,
              cacheBytes: sessionCache,
              sessionUpdatedAt: ref.updatedAt,
              runtimeMtimeMs: entry.runtimeMtimeMs,
              rewindMtimeMs: entry.rewindMtimeMs,
              scannedAtMs: now.millisecondsSinceEpoch,
            );
            measuredSinceFlush++;
            if (measuredSinceFlush >= _cursorFlushEvery) {
              measuredSinceFlush = 0;
              await flush();
            }
          }
        }
        record(
          entry,
          SessionUsage(
            ref: ref,
            bytes: sessionBytes,
            logBytes: sessionLog,
            cacheBytes: sessionCache,
          ),
          fromCache: false,
        );
        if (!completed) break;
      }
    }

    // Persist whatever was measured before completion *or* cancellation; a
    // cancelled scan is the resume checkpoint for the next visit.
    await flush();
    final cursorsIntact = completed && !(isCancelled?.call() ?? false);
    if (cursorsIntact && cursorStore != null) {
      await cursorStore!.prune({
        for (final ref in refs) StorageScanCursor.keyFor(ref),
      });
    }
    return StorageUsage(
      sessions: [
        for (final session in sessions)
          if (session != null) session,
      ],
      totalBytes: totalBytes,
      runtimeLogBytes: logBytes,
      cliCacheBytes: cacheBytes,
      measurable: measurable,
      scannedAt: now,
      cacheHits: cacheHits,
    );
  }

  Future<StorageUsage> _scanWithWorker(
    List<SessionRef> refs, {
    required Map<String, StorageScanCursor> cursors,
    required bool force,
    required DateTime now,
    required void Function(StorageScanProgress progress)? onProgress,
    required bool Function()? isCancelled,
  }) async {
    final sessions = List<SessionUsage?>.filled(refs.length, null);
    final pending = <String, _PendingSession>{};
    final pendingCursors = <String, StorageScanCursor>{};
    var totalBytes = 0;
    var logBytes = 0;
    var cacheBytes = 0;
    var cacheHits = 0;
    var cachedBytes = 0;
    var measuredSinceFlush = 0;
    var completed = true;

    Future<void> flush() async {
      if (pendingCursors.isEmpty) return;
      final batch = Map<String, StorageScanCursor>.of(pendingCursors);
      pendingCursors.clear();
      await cursorStore?.saveBatch(batch);
    }

    // Reuse cursors exactly as the port path does, then hand only the stale
    // sessions to the worker. Cached sessions are reported first so `done`
    // advances before the first (slow) measurement starts.
    final plan = <_ScanPlan>[];
    for (var i = 0; i < refs.length; i++) {
      if (isCancelled?.call() ?? false) {
        completed = false;
        break;
      }
      final ref = refs[i];
      final runtimeMtime = await _mtimeMs(ref, 'runtime');
      final rewindMtime = await _mtimeMs(ref, 'rewind');
      final cursor = force ? null : cursors[StorageScanCursor.keyFor(ref)];
      plan.add(
        _ScanPlan(
          ref: ref,
          index: i,
          cursor: cursor,
          runtimeMtimeMs: runtimeMtime,
          rewindMtimeMs: rewindMtime,
          reusable: _reusable(
            cursor,
            ref,
            now,
            runtimeMtime: runtimeMtime,
            rewindMtime: rewindMtime,
          ),
        ),
      );
    }

    if (completed) {
      for (final entry in plan) {
        if (!entry.reusable) continue;
        final cached = entry.cursor!;
        sessions[entry.index] = SessionUsage(
          ref: entry.ref,
          bytes: cached.bytes,
          logBytes: cached.logBytes,
          cacheBytes: cached.cacheBytes,
        );
        totalBytes += cached.bytes;
        logBytes += cached.logBytes;
        cacheBytes += cached.cacheBytes;
        cachedBytes += cached.bytes;
        cacheHits++;
        onProgress?.call(
          StorageScanProgress(
            stage: StorageScanStage.measuring,
            done: cacheHits,
            total: refs.length,
            bytes: totalBytes,
            fromCache: true,
          ),
        );
      }
      for (final entry in plan) {
        if (entry.reusable) continue;
        pending[StorageScanCursor.keyFor(entry.ref)] = _PendingSession(
          ref: entry.ref,
          index: entry.index,
        );
      }
    }

    var workerErrored = false;
    if (pending.isNotEmpty && completed) {
      final start = StorageScanWorkerStart(
        root: storage.paths.basePath,
        specs: rules.tools,
        sessions: [
          for (final entry in pending.values)
            StorageScanWorkerSession(
              workspaceId: entry.ref.workspaceId,
              sessionId: entry.ref.sessionId,
              dir: entry.ref.dir,
            ),
        ],
      );
      // Time each session on the host side: the worker measures in the
      // isolate, so the elapsed time is only visible here.
      final runStopwatch = Stopwatch()..start();
      int? sessionStartMs;
      await for (final event in workerClient!.run(start)) {
        if (isCancelled?.call() ?? false) {
          if (completed) {
            completed = false;
            workerClient!.cancel();
          }
        }
        if (event is StorageScanWorkerProgress) {
          sessionStartMs ??= runStopwatch.elapsedMilliseconds;
          onProgress?.call(
            StorageScanProgress(
              stage: StorageScanStage.measuring,
              done: cacheHits + event.done,
              total: refs.length,
              bytes: cachedBytes + event.bytes,
            ),
          );
        } else if (event is StorageScanWorkerResult) {
          final entry = pending['${event.workspaceId}/${event.sessionId}'];
          if (entry == null) continue;
          final elapsedMs =
              runStopwatch.elapsedMilliseconds -
              (sessionStartMs ?? runStopwatch.elapsedMilliseconds);
          sessionStartMs = null;
          if (elapsedMs > _slowSessionMs) {
            appLogger.i(
              '[storage-scan] slow session=${event.workspaceId}/'
              '${event.sessionId} elapsed=${elapsedMs}ms '
              'bytes=${event.bytes}',
            );
          }
          sessions[entry.index] = SessionUsage(
            ref: entry.ref,
            bytes: event.bytes,
            logBytes: event.logBytes,
            cacheBytes: event.cacheBytes,
          );
          totalBytes += event.bytes;
          logBytes += event.logBytes;
          cacheBytes += event.cacheBytes;
          pendingCursors[entry.key] = StorageScanCursor(
            bytes: event.bytes,
            logBytes: event.logBytes,
            cacheBytes: event.cacheBytes,
            sessionUpdatedAt: entry.ref.updatedAt,
            runtimeMtimeMs: event.runtimeMtimeMs,
            rewindMtimeMs: event.rewindMtimeMs,
            scannedAtMs: now.millisecondsSinceEpoch,
          );
          measuredSinceFlush++;
          if (measuredSinceFlush >= _cursorFlushEvery) {
            measuredSinceFlush = 0;
            await flush();
          }
        } else if (event is StorageScanWorkerDone) {
          workerErrored = event.errored;
        }
      }
    }

    await flush();
    if (workerErrored) {
      throw StateError('storage scan worker reported an error');
    }
    final built = <SessionUsage>[];
    for (final session in sessions) {
      if (session == null) {
        // A cancelled run keeps whatever finished, in enumeration order.
        if (!completed) continue;
        throw StateError('storage scan worker did not report every session');
      }
      built.add(session);
    }
    final cursorsIntact = completed && !(isCancelled?.call() ?? false);
    if (cursorsIntact && cursorStore != null) {
      await cursorStore!.prune({
        for (final ref in refs) StorageScanCursor.keyFor(ref),
      });
    }
    return StorageUsage(
      sessions: built,
      totalBytes: totalBytes,
      runtimeLogBytes: logBytes,
      cliCacheBytes: cacheBytes,
      measurable: true,
      scannedAt: now,
      cacheHits: cacheHits,
    );
  }

  Future<int> _mtimeMs(SessionRef ref, String child) async {
    final stat = await _fs.lstat(_fs.pathContext.join(ref.dir, child));
    return stat.mtime?.millisecondsSinceEpoch ?? 0;
  }
}

/// One session's reuse decision, made before any measuring starts.
final class _ScanPlan {
  const _ScanPlan({
    required this.ref,
    required this.index,
    required this.cursor,
    required this.runtimeMtimeMs,
    required this.rewindMtimeMs,
    required this.reusable,
  });

  final SessionRef ref;

  /// Position in the caller's `refs` list; results are stored by this index so
  /// the returned order never depends on the cached-first walk.
  final int index;
  final StorageScanCursor? cursor;
  final int runtimeMtimeMs;
  final int rewindMtimeMs;
  final bool reusable;
}

/// One stale session queued for the worker.
final class _PendingSession {
  const _PendingSession({required this.ref, required this.index});

  final SessionRef ref;
  final int index;

  String get key => StorageScanCursor.keyFor(ref);
}
