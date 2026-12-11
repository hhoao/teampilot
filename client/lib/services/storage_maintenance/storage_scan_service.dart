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
    StoragePathRules? rules,
  }) : rules = rules ?? StoragePathRules();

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
            updatedAt: session.updatedAt != 0
                ? session.updatedAt
                : session.createdAt,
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
