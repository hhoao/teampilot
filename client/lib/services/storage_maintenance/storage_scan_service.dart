import 'dart:async';

import '../../models/app_session.dart';
import '../../models/workspace.dart';
import '../io/filesystem.dart';
import '../storage/home_storage.dart';
import 'directory_sizer.dart';
import 'session_catalog_port.dart';
import 'storage_path_rules.dart';
import 'storage_usage_models.dart';

/// Enumerates every session on the home plane and measures its directory.
class StorageScanService {
  StorageScanService({
    required this.storage,
    required this.catalog,
    required this.isBusy,
    this.sizer = const DirectorySizer(),
    required this.rules,
  });

  final HomeStorage storage;
  final SessionCatalogPort catalog;

  /// Running or open in this app instance; such sessions are never touched.
  final bool Function(String sessionId) isBusy;
  final DirectorySizer sizer;
  final StoragePathRules rules;

  Filesystem get _fs => storage.fs;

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
  }) async {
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
          onProgress: (measure) => onProgress?.call(
            StorageScanProgress(
              stage: StorageScanStage.measuring,
              done: i + 1,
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
        StorageScanProgress(
          stage: StorageScanStage.measuring,
          done: i + 1,
          total: refs.length,
          bytes: totalBytes,
        ),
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
