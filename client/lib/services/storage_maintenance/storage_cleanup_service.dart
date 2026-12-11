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
    StoragePathRules? rules,
  }) : rules = rules ?? StoragePathRules();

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
        onProgress?.call(
          CleanupProgress(done: i + 1, total: candidates.length),
        );
        continue;
      }
      try {
        // Re-check right before the delete: the session may have started
        // since the loop began.
        if (isBusy(sessionId)) {
          skippedBusy++;
        } else {
          await catalog.deleteSession(sessionId);
          releasedBytes += candidate.bytes;
          deletedSessions++;
        }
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
    final measurable = !_fs.isRemote;
    for (var i = 0; i < sessions.length; i++) {
      if (isCancelled?.call() ?? false) break;
      final session = sessions[i];
      if (isBusy(session.sessionId)) {
        skippedBusy++;
        onProgress?.call(CleanupProgress(done: i + 1, total: sessions.length));
        continue;
      }
      var becameBusy = false;
      for (final category in categories) {
        if (becameBusy) break;
        if (category == StorageCategory.oldSessions) continue;
        final List<String> targets;
        try {
          targets = await _targets(session.dir, category, isCancelled);
        } on Object catch (error) {
          failures.add(CleanupFailure(path: session.dir, message: '$error'));
          continue;
        }
        for (final target in targets) {
          if (isCancelled?.call() ?? false) break;
          try {
            // A remote plane skips the per-file walk: it costs minutes and the
            // report does not show bytes there anyway.
            final released = measurable
                ? (await sizer.measure(_fs, target)).bytes
                : 0;
            // Re-check right before the removal: the session may have started
            // while this run was measuring the tree.
            if (isBusy(session.sessionId)) {
              becameBusy = true;
              break;
            }
            await _fs.removeRecursive(target);
            releasedBytes += released;
            deletedPaths++;
          } on Object catch (error) {
            failures.add(CleanupFailure(path: target, message: '$error'));
          }
        }
      }
      if (becameBusy) skippedBusy++;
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
