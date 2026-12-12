import 'storage_usage_models.dart';

/// How long a session must have been untouched before its cached size is
/// trusted.
///
/// A directory's mtime changes when entries are added or removed, but **not**
/// when a file inside it grows — an appended runtime log leaves the directory
/// mtime unchanged. So matching `runtime`/`rewind` mtimes alone would keep
/// reporting stale bytes for a session that is still active. Anything updated
/// within the last 48 hours is re-measured unless its cursor was written by a
/// scan within the last 10 minutes (the display-only freshness window in
/// `StorageScanService`); older sessions are safe to reuse because they are no
/// longer being written to.
const Duration storageScanCursorFreshWindow = Duration(days: 2);

/// Last measured size of one session directory, plus the mtimes used to
/// invalidate it.
class StorageScanCursor {
  const StorageScanCursor({
    required this.bytes,
    required this.logBytes,
    required this.cacheBytes,
    required this.sessionUpdatedAt,
    required this.runtimeMtimeMs,
    required this.rewindMtimeMs,
    required this.scannedAtMs,
  });

  final int bytes;
  final int logBytes;
  final int cacheBytes;

  /// `SessionRef.updatedAt` at scan time.
  final int sessionUpdatedAt;

  /// `lstat(<session>/runtime).mtime` in ms; `0` when missing.
  final int runtimeMtimeMs;

  /// `lstat(<session>/rewind).mtime` in ms; `0` when missing.
  final int rewindMtimeMs;

  final int scannedAtMs;

  /// Stable cursor-store key: `<workspaceId>/<sessionId>`.
  static String keyFor(SessionRef session) =>
      '${session.workspaceId}/${session.sessionId}';

  Map<String, Object?> toJson() => {
    'bytes': bytes,
    'logBytes': logBytes,
    'cacheBytes': cacheBytes,
    'sessionUpdatedAt': sessionUpdatedAt,
    'runtimeMtimeMs': runtimeMtimeMs,
    'rewindMtimeMs': rewindMtimeMs,
    'scannedAtMs': scannedAtMs,
  };

  factory StorageScanCursor.fromJson(Map<String, Object?> json) =>
      StorageScanCursor(
        bytes: (json['bytes'] as num?)?.toInt() ?? 0,
        logBytes: (json['logBytes'] as num?)?.toInt() ?? 0,
        cacheBytes: (json['cacheBytes'] as num?)?.toInt() ?? 0,
        sessionUpdatedAt: (json['sessionUpdatedAt'] as num?)?.toInt() ?? 0,
        runtimeMtimeMs: (json['runtimeMtimeMs'] as num?)?.toInt() ?? 0,
        rewindMtimeMs: (json['rewindMtimeMs'] as num?)?.toInt() ?? 0,
        scannedAtMs: (json['scannedAtMs'] as num?)?.toInt() ?? 0,
      );
}
