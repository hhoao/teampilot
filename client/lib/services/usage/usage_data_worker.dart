import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_isolate/teampilot_isolate.dart';
import '../../models/session_usage_dashboard.dart';
import '../../models/session_usage_pricing.dart';
import 'usage_dashboard_engine.dart';
import 'usage_store.dart';

/// Raw event-store bytes plus account events that are already decoded.
///
/// A local store is opened by the worker itself ([UsageSource.localFile]) so
/// the UI isolate never copies the multi-MB file. A remote store is read on
/// the host and handed over as [TransferableTypedData].
final class UsageSource {
  UsageSource({required Uint8List eventsJsonl, this.cursorEvents = const []})
    : _bytes = TransferableTypedData.fromList([eventsJsonl]),
      path = null;

  /// The worker opens [localPath] on its own isolate. Only valid when the
  /// store is a local file; remote planes must use the bytes constructor.
  UsageSource.localFile({
    required String localPath,
    this.cursorEvents = const [],
  }) : _bytes = null,
       path = localPath;

  final TransferableTypedData? _bytes;
  final String? path;
  final List<SessionUsageEvent> cursorEvents;

  factory UsageSource.fromEvents(List<SessionUsageEvent> events) {
    final buffer = StringBuffer();
    for (final event in events) {
      buffer.writeln(jsonEncode({'rev': 0, 'event': event.toJson()}));
    }
    return UsageSource(
      eventsJsonl: Uint8List.fromList(utf8.encode(buffer.toString())),
    );
  }

  /// True when the worker must read [path] instead of [materialize].
  bool get readsInWorker => path != null;

  /// Bytes for callers that decode on this isolate. A local-file source is
  /// read synchronously here; the worker itself uses the async reader so the
  /// UI isolate never blocks on the store.
  Uint8List materialize() {
    final bytes = _bytes;
    if (bytes != null) return bytes.materialize().asUint8List();
    try {
      return File(path!).readAsBytesSync();
    } on FileSystemException {
      return Uint8List(0);
    }
  }
}

/// Everything the worker needs to (re)load the event set and build a dashboard.
final class UsageLoad {
  const UsageLoad({
    required this.source,
    required this.attribution,
    required this.pricing,
    required this.filter,
    required this.nowMs,
  });

  final UsageSource source;
  final UsageAttribution attribution;
  final UsagePricingCatalog pricing;
  final UsageFilter filter;
  final int nowMs;
}

/// One batch to dedupe against the store at [path], whose current on-disk
/// state is identified by [fingerprint].
final class UsageUpsertRequest {
  const UsageUpsertRequest({
    required this.path,
    required this.fingerprint,
    required this.events,
  });

  final String path;
  final String fingerprint;
  final List<SessionUsageEvent> events;
}

/// What the worker decided to append. [lines] is empty when every event was
/// already current, so the caller can skip the file write entirely.
final class UsageUpsertPlan {
  const UsageUpsertPlan({
    required this.inserted,
    required this.updated,
    required this.skipped,
    required this.lineCount,
    required this.lines,
  });

  final int inserted;
  final int updated;
  final int skipped;

  /// Store line count after [lines] are appended.
  final int lineCount;
  final String lines;
}

/// Line and event counts of a store, used for compaction decisions without
/// pulling the file into the UI isolate.
final class UsageStoreSnapshot {
  const UsageStoreSnapshot({required this.lineCount, required this.eventCount});

  final int lineCount;
  final int eventCount;
}

/// The resident worker's view of the append-only store: it keeps the parsed
/// latest-revision index so an upsert never re-reads the multi-MB file on the
/// UI isolate.
abstract interface class UsageStoreWorker {
  /// Applies [request] to the worker's index and returns the lines to append.
  ///
  /// The index is updated optimistically; call [markStoreFingerprint] once the
  /// append succeeded, or [reloadStore] when it failed.
  Future<UsageUpsertPlan> planUpsert(UsageUpsertRequest request);

  Future<UsageStoreSnapshot> storeSnapshot({
    required String path,
    required String fingerprint,
  });

  Future<void> markStoreFingerprint(String path, String fingerprint);

  Future<void> reloadStore(String path);
}

/// Parses the append-only store into the latest revision per request id,
/// overlays account events, and sorts by timestamp.
List<SessionUsageEvent> decodeUsageEvents(UsageSource source) =>
    decodeUsageEventsBytes(
      source.materialize(),
      cursorEvents: source.cursorEvents,
    );

/// [decodeUsageEvents] for bytes that were already materialized (or read by
/// the worker from a local file).
List<SessionUsageEvent> decodeUsageEventsBytes(
  Uint8List bytes, {
  List<SessionUsageEvent> cursorEvents = const [],
}) {
  final raw = utf8.decode(bytes, allowMalformed: true);
  final index = <String, ({SessionUsageEvent event, int revision})>{};
  for (final line in const LineSplitter().convert(raw)) {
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
        index[event.requestId] = (event: event, revision: revision);
      }
    } on Object {
      // A crash can leave a torn last line in the append-only store.
    }
  }
  final merged = <String, SessionUsageEvent>{
    for (final entry in index.entries) entry.key: entry.value.event,
  };
  for (final event in cursorEvents) {
    merged[event.requestId] = event;
  }
  final events = merged.values.toList();
  events.sort((a, b) => a.timestampMs.compareTo(b.timestampMs));
  return events;
}

/// Owns the decoded events and the dashboard memo. Shared by both worker
/// implementations so there is one definition of load/compute.
final class _UsageState {
  final UsageDashboardEngine _engine = UsageDashboardEngine();
  List<SessionUsageEvent> _events = const [];
  UsageAttribution _attribution = const UsageAttribution();
  UsagePricingCatalog _pricing = const UsagePricingCatalog();

  Future<UsageDashboard> load(UsageLoad input) async {
    final bytes = input.source.readsInWorker
        ? await _readLocalStore(input.source.path!)
        : input.source.materialize();
    _events = decodeUsageEventsBytes(
      bytes,
      cursorEvents: input.source.cursorEvents,
    );
    _attribution = input.attribution;
    _pricing = input.pricing;
    _engine.clearCache();
    return _dashboard(input.filter, input.nowMs);
  }

  UsageDashboard compute(
    UsageFilter filter,
    int nowMs, {
    UsagePricingCatalog? pricing,
  }) {
    if (pricing != null) {
      _pricing = pricing;
      _engine.clearCache();
    }
    return _dashboard(filter, nowMs);
  }

  UsageDashboard _dashboard(UsageFilter filter, int nowMs) =>
      _engine.dashboardFor(
        events: _events,
        attribution: _attribution,
        pricing: _pricing,
        filter: filter,
        nowMs: nowMs,
      );
}

Future<Uint8List> _readLocalStore(String path) async {
  try {
    return await File(path).readAsBytes();
  } on FileSystemException {
    return Uint8List(0);
  }
}

final class _UsageStoreRecord {
  const _UsageStoreRecord(this.event, this.revision);

  final SessionUsageEvent event;
  final int revision;
}

final class _UsageStoreIndex {
  _UsageStoreIndex(this.fingerprint, this.records, this.lineCount);

  String fingerprint;
  final Map<String, _UsageStoreRecord> records;
  int lineCount;
}

/// Store index owned by whichever isolate runs the upsert planner. The
/// fingerprint is the file's size/mtime, so an external rewrite (compaction or
/// another process) triggers a re-read instead of a stale dedupe.
final class _UsageStoreState {
  final Map<String, _UsageStoreIndex> _indexes = {};

  Future<UsageUpsertPlan> planUpsert(UsageUpsertRequest request) async {
    final index = await _indexFor(request.path, request.fingerprint);
    final buffer = StringBuffer();
    var inserted = 0;
    var updated = 0;
    var skipped = 0;
    for (final event in request.events) {
      if (event.requestId.isEmpty || !event.hasBillableTokens) {
        skipped++;
        continue;
      }
      final previous = index.records[event.requestId];
      if (previous == null) {
        index.records[event.requestId] = _UsageStoreRecord(event, 0);
        buffer.writeln(jsonEncode({'rev': 0, 'event': event.toJson()}));
        inserted++;
        continue;
      }
      if (!shouldReplaceUsageEvent(previous.event, event)) {
        skipped++;
        continue;
      }
      final revision = previous.revision + 1;
      index.records[event.requestId] = _UsageStoreRecord(event, revision);
      buffer.writeln(jsonEncode({'rev': revision, 'event': event.toJson()}));
      updated++;
    }
    final lines = buffer.toString();
    index.lineCount += '\n'.allMatches(lines).length;
    return UsageUpsertPlan(
      inserted: inserted,
      updated: updated,
      skipped: skipped,
      lineCount: index.lineCount,
      lines: lines,
    );
  }

  Future<UsageStoreSnapshot> snapshot({
    required String path,
    required String fingerprint,
  }) async {
    final index = await _indexFor(path, fingerprint);
    return UsageStoreSnapshot(
      lineCount: index.lineCount,
      eventCount: index.records.length,
    );
  }

  void markFingerprint(String path, String fingerprint) {
    _indexes[path]?.fingerprint = fingerprint;
  }

  void reload(String path) => _indexes.remove(path);

  Future<_UsageStoreIndex> _indexFor(String path, String fingerprint) async {
    final cached = _indexes[path];
    if (cached != null && cached.fingerprint == fingerprint) return cached;
    final parsed = _parseUsageStoreIndex(await _readLocalStore(path));
    final index = _UsageStoreIndex(
      fingerprint,
      parsed.records,
      parsed.lineCount,
    );
    _indexes[path] = index;
    return index;
  }
}

({Map<String, _UsageStoreRecord> records, int lineCount}) _parseUsageStoreIndex(
  Uint8List bytes,
) {
  final records = <String, _UsageStoreRecord>{};
  var lineCount = 0;
  final raw = utf8.decode(bytes, allowMalformed: true);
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
      final previous = records[event.requestId];
      if (previous == null || revision >= previous.revision) {
        records[event.requestId] = _UsageStoreRecord(event, revision);
      }
    } on Object {
      // A crash can leave a torn last line in the append-only store.
    }
  }
  return (records: records, lineCount: lineCount);
}

/// The UI isolate only ever receives a [UsageDashboard], never the event list.
abstract interface class UsageDataWorker {
  Future<UsageDashboard> load(UsageLoad input);

  Future<UsageDashboard> compute(
    UsageFilter filter,
    int nowMs, {
    UsagePricingCatalog? pricing,
  });

  void close();
}

/// Runs on the calling isolate. Used by tests and as the default.
final class InlineUsageDataWorker implements UsageDataWorker, UsageStoreWorker {
  final _UsageState _state = _UsageState();
  final _UsageStoreState _store = _UsageStoreState();

  @override
  Future<UsageDashboard> load(UsageLoad input) => _state.load(input);

  @override
  Future<UsageDashboard> compute(
    UsageFilter filter,
    int nowMs, {
    UsagePricingCatalog? pricing,
  }) => Future.value(_state.compute(filter, nowMs, pricing: pricing));

  @override
  Future<UsageUpsertPlan> planUpsert(UsageUpsertRequest request) =>
      _store.planUpsert(request);

  @override
  Future<UsageStoreSnapshot> storeSnapshot({
    required String path,
    required String fingerprint,
  }) => _store.snapshot(path: path, fingerprint: fingerprint);

  @override
  Future<void> markStoreFingerprint(String path, String fingerprint) async =>
      _store.markFingerprint(path, fingerprint);

  @override
  Future<void> reloadStore(String path) async => _store.reload(path);

  @override
  void close() {}
}

/// One resident isolate, spawned on first use. A long-lived spawn avoids the
/// per-request `compute()` copies and the debug cold-start hang of
/// `Isolate.run`.
final class IsolateUsageDataWorker
    implements UsageDataWorker, UsageStoreWorker {
  IsolateUsageDataWorker({WorkerLauncher? launcher})
    : _launcher = launcher ?? const IsolateWorkerLauncher();

  final WorkerLauncher _launcher;
  WorkerHandle? _handle;
  WorkerRpcClient? _rpc;
  Future<void>? _started;
  bool _closed = false;

  @override
  Future<UsageDashboard> load(UsageLoad input) => _call(_LoadRequest(input));

  @override
  Future<UsageDashboard> compute(
    UsageFilter filter,
    int nowMs, {
    UsagePricingCatalog? pricing,
  }) => _call(_ComputeRequest(filter, nowMs, pricing));

  @override
  Future<UsageUpsertPlan> planUpsert(UsageUpsertRequest request) =>
      _call(_StorePlanRequest(request));

  @override
  Future<UsageStoreSnapshot> storeSnapshot({
    required String path,
    required String fingerprint,
  }) => _call(_StoreSnapshotRequest(path, fingerprint));

  @override
  Future<void> markStoreFingerprint(String path, String fingerprint) async {
    await _call<Object?>(_StoreMarkRequest(path, fingerprint));
  }

  @override
  Future<void> reloadStore(String path) async {
    await _call<Object?>(_StoreReloadRequest(path));
  }

  Future<R> _call<R>(Object request) async {
    await _ensureStarted();
    final rpc = _rpc;
    if (rpc == null) throw StateError('usage worker closed');
    return rpc.call<R>(request);
  }

  Future<void> _ensureStarted() => _started ??= _start();

  Future<void> _start() async {
    try {
      final handle = await _launcher.spawn<_UsageStart>(
        debugName: 'usage-dashboard-worker',
        main: _usageWorkerEntry,
        start: const _UsageStart(),
      );
      if (_closed) {
        handle.commands.send(const _UsageCloseRequest());
        unawaited(handle.close());
        return;
      }
      _handle = handle;
      _rpc = WorkerRpcClient(
        handle,
        serial: true,
        onFailure: (error, stackTrace) => _onWorkerFailure(handle),
      );
    } on Object {
      _started = null;
      rethrow;
    }
  }

  void _onWorkerFailure(WorkerHandle handle) {
    if (_closed) return;
    _rpc = null;
    _handle = null;
    _started = null;
    // The isolate is gone; release the ports instead of leaving them open.
    unawaited(handle.release());
  }

  @override
  void close() {
    _closed = true;
    final rpc = _rpc;
    _rpc = null;
    rpc?.dispose();
    final handle = _handle;
    _handle = null;
    if (handle != null) {
      handle.commands.send(const _UsageCloseRequest());
      unawaited(handle.close());
    }
  }
}

final class _LoadRequest {
  const _LoadRequest(this.input);

  final UsageLoad input;
}

final class _ComputeRequest {
  const _ComputeRequest(this.filter, this.nowMs, this.pricing);

  final UsageFilter filter;
  final int nowMs;
  final UsagePricingCatalog? pricing;
}

final class _StorePlanRequest {
  const _StorePlanRequest(this.request);

  final UsageUpsertRequest request;
}

final class _StoreSnapshotRequest {
  const _StoreSnapshotRequest(this.path, this.fingerprint);

  final String path;
  final String fingerprint;
}

final class _StoreMarkRequest {
  const _StoreMarkRequest(this.path, this.fingerprint);

  final String path;
  final String fingerprint;
}

final class _StoreReloadRequest {
  const _StoreReloadRequest(this.path);

  final String path;
}

final class _UsageStart {
  const _UsageStart();
}

final class _UsageCloseRequest {
  const _UsageCloseRequest();
}

@pragma('vm:entry-point')
void _usageWorkerEntry(WorkerBootstrap<_UsageStart> bootstrap) {
  final host = WorkerHost.start(bootstrap.hostPort);
  final state = _UsageState();
  final store = _UsageStoreState();
  WorkerRpcHost.start(
    host,
    serial: true,
    handle: (payload) async {
      if (payload is _LoadRequest) {
        return state.load(payload.input);
      }
      if (payload is _ComputeRequest) {
        return state.compute(
          payload.filter,
          payload.nowMs,
          pricing: payload.pricing,
        );
      }
      if (payload is _StorePlanRequest) {
        return store.planUpsert(payload.request);
      }
      if (payload is _StoreSnapshotRequest) {
        return store.snapshot(
          path: payload.path,
          fingerprint: payload.fingerprint,
        );
      }
      if (payload is _StoreMarkRequest) {
        store.markFingerprint(payload.path, payload.fingerprint);
        return null;
      }
      if (payload is _StoreReloadRequest) {
        store.reload(payload.path);
        return null;
      }
      throw StateError('unknown usage request: $payload');
    },
    onControl: (message) {
      if (message is _UsageCloseRequest) host.dispose();
    },
  );
}
