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
