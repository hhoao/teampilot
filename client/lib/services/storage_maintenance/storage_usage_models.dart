/// The three cleanup groups shown in Settings → Storage.
enum StorageCategory { oldSessions, runtimeLogs, cliCaches }

/// Which half of a scan is running.
///
/// Enumeration resolves workspaces to sessions; measuring walks each session
/// directory. [StorageScanProgress.total] means workspaces or sessions
/// depending on the stage, so the UI must label them differently.
enum StorageScanStage { enumerating, measuring }

/// Progress for one scan, tagged with the stage it belongs to.
class StorageScanProgress {
  const StorageScanProgress({
    required this.stage,
    required this.done,
    required this.total,
    required this.bytes,
    this.fromCache = false,
  });

  final StorageScanStage stage;
  final int done;
  final int total;
  final int bytes;

  /// Whether this session was served from the persisted cursor store instead
  /// of being measured.
  final bool fromCache;
}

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
    this.cacheHits = 0,
  });

  final List<SessionUsage> sessions;
  final int totalBytes;
  final int runtimeLogBytes;
  final int cliCacheBytes;

  /// False on remote planes, where per-file `lstat` is too expensive.
  final bool measurable;
  final DateTime scannedAt;

  /// Sessions whose sizes came from the persisted cursor store.
  final int cacheHits;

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

  /// Every session last updated before [cutoffDays] ago, regardless of pin or
  /// running state. This scopes the disposable categories: their bytes only
  /// count for sessions inside the retention window.
  List<SessionUsage> sessionsBefore(int cutoffDays, {DateTime? now}) {
    final cutoff = (now ?? DateTime.now())
        .subtract(Duration(days: cutoffDays))
        .millisecondsSinceEpoch;
    return [
      for (final session in sessions)
        if (session.ref.updatedAt < cutoff) session,
    ];
  }

  /// Log bytes held by sessions older than [cutoffDays].
  int runtimeLogBytesBefore(int cutoffDays, {DateTime? now}) => sessionsBefore(
    cutoffDays,
    now: now,
  ).fold(0, (sum, session) => sum + session.logBytes);

  /// CLI cache bytes held by sessions older than [cutoffDays].
  int cliCacheBytesBefore(int cutoffDays, {DateTime? now}) => sessionsBefore(
    cutoffDays,
    now: now,
  ).fold(0, (sum, session) => sum + session.cacheBytes);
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
