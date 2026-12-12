import 'dart:convert';

import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_isolate/teampilot_isolate.dart';
import '../io/filesystem.dart';
import 'usage_data_worker.dart';
import 'usage_store.dart';

final class _UsageRecord {
  const _UsageRecord(this.event, this.revision);

  final SessionUsageEvent event;
  final int revision;
}

/// Append-only JSONL store with an in-memory latest-revision index.
///
/// A correction is another line with the same `requestId` and a higher `rev`.
/// The file is never rewritten, so a crash can only leave an extra line, never
/// a torn earlier record. JSONL (not SQLite) keeps this usable on an SSH home
/// plane where `sqlite3` cannot open an SFTP path.
///
/// When a [UsageStoreWorker] is supplied (local home planes), upserts are
/// planned by the resident worker that already decoded the store, so the UI
/// isolate never reads the multi-MB file just to append a few lines.
class JsonUsageStore implements UsageStore {
  JsonUsageStore({
    required Filesystem fs,
    required String filePath,
    UsageStoreWorker? worker,
  }) : _fs = fs,
       _path = filePath,
       _worker = worker;

  final Filesystem _fs;
  final String _path;
  final UsageStoreWorker? _worker;
  final LockPool _locks = LockPool();

  Map<String, _UsageRecord>? _index;
  String? _fingerprint;
  var _lineCount = 0;
  var _sizeBytes = 0;
  bool _needsLeadingNewline = false;

  Future<String> _fileFingerprint() async {
    final stat = await _fs.stat(_path);
    _sizeBytes = stat.size ?? 0;
    return '${stat.size ?? -1}:${stat.mtime?.millisecondsSinceEpoch ?? -1}';
  }

  Future<Map<String, _UsageRecord>> _load() async {
    final fingerprint = await _fileFingerprint();
    final cached = _index;
    if (cached != null && _fingerprint == fingerprint) return cached;

    final raw = await _fs.readString(_path);
    _needsLeadingNewline = raw != null && raw.isNotEmpty && !raw.endsWith('\n');
    final parsed = raw == null
        ? (index: <String, _UsageRecord>{}, lineCount: 0)
        : await runCompute(
            () => _parseUsageIndex(raw),
            debugName: 'usage-store-parse',
          );
    _index = parsed.index;
    _lineCount = parsed.lineCount;
    _fingerprint = fingerprint;
    return parsed.index;
  }

  @override
  Future<UsageAppendResult> upsert(Iterable<SessionUsageEvent> events) {
    final batch = events is List<SessionUsageEvent>
        ? events
        : events.toList(growable: false);
    // A scan that found nothing must not pull the whole store into memory just
    // to append zero lines.
    if (batch.isEmpty) {
      return Future.value(const UsageAppendResult());
    }
    final worker = _worker;
    if (worker != null) return _upsertWithWorker(worker, batch);
    return _upsertLocally(batch);
  }

  Future<UsageAppendResult> _upsertLocally(List<SessionUsageEvent> batch) {
    return _locks.synchronized(_path, () async {
      final current = await _load();
      final next = Map<String, _UsageRecord>.of(current);
      final buffer = StringBuffer();
      var inserted = 0;
      var updated = 0;
      var skipped = 0;

      if (_needsLeadingNewline && batch.isNotEmpty) {
        buffer.write('\n');
      }

      for (final event in batch) {
        if (event.requestId.isEmpty || !event.hasBillableTokens) {
          skipped++;
          continue;
        }
        final previous = next[event.requestId];
        if (previous == null) {
          next[event.requestId] = _UsageRecord(event, 0);
          buffer.writeln(jsonEncode({'rev': 0, 'event': event.toJson()}));
          inserted++;
          continue;
        }
        if (!shouldReplaceUsageEvent(previous.event, event)) {
          skipped++;
          continue;
        }
        final revision = previous.revision + 1;
        next[event.requestId] = _UsageRecord(event, revision);
        buffer.writeln(jsonEncode({'rev': revision, 'event': event.toJson()}));
        updated++;
      }

      if (buffer.isNotEmpty) {
        final text = buffer.toString();
        try {
          await _fs.appendString(_path, text);
        } on Object {
          // The in-memory index may no longer match a partially appended file.
          _index = null;
          _fingerprint = null;
          _lineCount = 0;
          rethrow;
        }
        _index = next;
        _lineCount += '\n'.allMatches(text).length;
        _needsLeadingNewline = false;
        _fingerprint = await _fileFingerprint();
      }
      return UsageAppendResult(
        inserted: inserted,
        updated: updated,
        skipped: skipped,
      );
    });
  }

  Future<UsageAppendResult> _upsertWithWorker(
    UsageStoreWorker worker,
    List<SessionUsageEvent> batch,
  ) {
    return _locks.synchronized(_path, () async {
      final fingerprint = await _fileFingerprint();
      final plan = await worker.planUpsert(
        UsageUpsertRequest(
          path: _path,
          fingerprint: fingerprint,
          events: batch,
        ),
      );
      if (plan.lines.isEmpty) {
        return UsageAppendResult(
          inserted: plan.inserted,
          updated: plan.updated,
          skipped: plan.skipped,
        );
      }

      final needsLeadingNewline = await _hasTornLastLine();
      final text = needsLeadingNewline ? '\n${plan.lines}' : plan.lines;
      try {
        await _fs.appendString(_path, text);
      } on Object {
        // The worker applied the plan optimistically; make it re-read the file.
        try {
          await worker.reloadStore(_path);
        } on Object {
          // The next plan reloads anyway when the fingerprint differs.
        }
        rethrow;
      }

      final nextFingerprint = await _fileFingerprint();
      try {
        await worker.markStoreFingerprint(_path, nextFingerprint);
      } on Object {
        // The append succeeded; a dead worker reloads from disk next time.
      }
      _index = null;
      _lineCount = plan.lineCount;
      _needsLeadingNewline = false;
      return UsageAppendResult(
        inserted: plan.inserted,
        updated: plan.updated,
        skipped: plan.skipped,
      );
    });
  }

  /// Whether the file ends without a newline (a torn last line from a crash),
  /// so the next append needs a separating newline.
  Future<bool> _hasTornLastLine() async {
    final stat = await _fs.stat(_path);
    final size = stat.size ?? 0;
    if (size == 0) return false;
    final tail = await _fs.readBytesRange(_path, size - 1, 1);
    return tail != null && tail.isNotEmpty && tail.last != 0x0a;
  }

  Future<UsageStoreStats> stats() async {
    final worker = _worker;
    if (worker != null) {
      final fingerprint = await _fileFingerprint();
      final snapshot = await worker.storeSnapshot(
        path: _path,
        fingerprint: fingerprint,
      );
      return UsageStoreStats(
        lineCount: snapshot.lineCount,
        eventCount: snapshot.eventCount,
        sizeBytes: _sizeBytes,
      );
    }
    final index = await _load();
    return UsageStoreStats(
      lineCount: _lineCount,
      eventCount: index.length,
      sizeBytes: _sizeBytes,
    );
  }

  /// Rewrites the file with the latest revision per request id.
  ///
  /// When [retainAfterMs] is set, events older than that timestamp are dropped.
  /// The rewrite is atomic; failures leave the old file intact.
  Future<UsageCompactResult> compact({int? retainAfterMs}) {
    return _locks.synchronized(_path, () async {
      final current = await _load();
      final beforeLines = _lineCount;
      final next = <String, _UsageRecord>{};
      for (final entry in current.entries) {
        final event = entry.value.event;
        if (retainAfterMs != null && event.timestampMs < retainAfterMs) {
          continue;
        }
        next[entry.key] = _UsageRecord(event, 0);
      }
      final buffer = StringBuffer();
      for (final record in next.values) {
        buffer.writeln(jsonEncode({'rev': 0, 'event': record.event.toJson()}));
      }
      await _fs.atomicWrite(_path, buffer.toString());
      _index = next;
      _lineCount = next.length;
      _needsLeadingNewline = false;
      _fingerprint = await _fileFingerprint();
      final worker = _worker;
      if (worker != null) {
        try {
          await worker.reloadStore(_path);
        } on Object {
          // The next plan reloads when the fingerprint differs.
        }
      }
      return UsageCompactResult(
        beforeLines: beforeLines,
        afterEvents: next.length,
        removedLines: beforeLines - next.length,
        removedEvents: current.length - next.length,
      );
    });
  }

  Future<UsageCompactResult?> maybeCompact({
    int threshold = 20000,
    int? retainAfterMs,
  }) async {
    final worker = _worker;
    if (worker != null) {
      final fingerprint = await _fileFingerprint();
      final snapshot = await worker.storeSnapshot(
        path: _path,
        fingerprint: fingerprint,
      );
      if (snapshot.lineCount < threshold) return null;
      // Rewriting a file with no redundant revisions costs a full encode plus
      // a multi-MB write and shrinks nothing.
      if (retainAfterMs == null && snapshot.lineCount == snapshot.eventCount) {
        return null;
      }
      return compact(retainAfterMs: retainAfterMs);
    }
    final index = await _load();
    if (_lineCount < threshold) return null;
    // Rewriting a file with no redundant revisions costs a full encode plus a
    // multi-MB write and shrinks nothing.
    if (retainAfterMs == null && _lineCount == index.length) return null;
    return compact(retainAfterMs: retainAfterMs);
  }

  @override
  Future<List<SessionUsageEvent>> readLatest() async {
    final index = await _load();
    final events = [for (final record in index.values) record.event];
    events.sort((a, b) => a.timestampMs.compareTo(b.timestampMs));
    return events;
  }
}

/// Parses the append-only file off the UI isolate. Runs top-level so
/// [Isolate.run] can send it without capturing the store.
({Map<String, _UsageRecord> index, int lineCount}) _parseUsageIndex(
  String raw,
) {
  final index = <String, _UsageRecord>{};
  var lineCount = 0;
  for (final line in const LineSplitter().convert(raw)) {
    lineCount++;
    if (line.trim().isEmpty) continue;
    try {
      final decoded = jsonDecode(line);
      if (decoded is! Map) continue;
      final revision = (decoded['rev'] as num?)?.toInt() ?? 0;
      final eventRaw = decoded['event'];
      if (eventRaw is! Map) continue;
      final event = SessionUsageEvent.fromJson(
        Map<String, Object?>.from(eventRaw),
      );
      if (event.requestId.isEmpty) continue;
      final previous = index[event.requestId];
      if (previous == null || revision >= previous.revision) {
        index[event.requestId] = _UsageRecord(event, revision);
      }
    } on Object {
      continue;
    }
  }
  return (index: index, lineCount: lineCount);
}
