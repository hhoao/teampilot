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
    final merged = const CleanupReport(
      releasedBytes: 10,
      deletedSessions: 1,
    ).merge(const CleanupReport(releasedBytes: 5, deletedPaths: 2));

    expect(merged.releasedBytes, 15);
    expect(merged.deletedSessions, 1);
    expect(merged.deletedPaths, 2);
  });
}
