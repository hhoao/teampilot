import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'history_pagination.dart';
import 'history_worker_pool.dart';

final class RuntimeHistoryReader implements HistoryReader {
  RuntimeHistoryReader({
    required AgentRegistry registry,
    required Future<AgentFileSystem> Function(HistoryContext context)
    fileSystemResolver,
    required String Function() snapshotIdGenerator,
    HistoryWorkerPool? workerPool,
  }) : _registry = registry,
       _fileSystemResolver = fileSystemResolver,
       _snapshotIdGenerator = snapshotIdGenerator,
       _workerPool =
           workerPool ??
           HistoryWorkerPool(
             factoryResolver: (context) =>
                 registry.capability<HistoryWorkerFactory>(context.agentId) ??
                 (throw StateError(
                   'History worker factory is unavailable for ${context.agentId.value}',
                 )),
           );

  final AgentRegistry _registry;
  final Future<AgentFileSystem> Function(HistoryContext context)
  _fileSystemResolver;
  final String Function() _snapshotIdGenerator;
  final HistoryWorkerPool _workerPool;
  final Map<HistoryContext, Future<void>> _tails = {};
  final Map<HistoryContext, TranscriptSource> _sources = {};
  final Map<HistoryContext, String> _sourceRevisions = {};
  final Map<HistoryContext, HistorySnapshot> _latest = {};
  final Map<String, HistorySnapshot> _snapshots = {};
  final Map<HistoryCursor, HistoryPage> _pages = {};
  final _snapshotController = StreamController<HistorySnapshot>.broadcast();
  bool _closed = false;
  Future<void>? _closeFuture;

  @override
  Stream<HistorySnapshot> snapshots() => _snapshotController.stream;

  @override
  Future<HistorySnapshot?> locate(HistoryContext context) {
    if (_closed) {
      return Future<HistorySnapshot?>.error(
        StateError('History reader is closed'),
      );
    }
    return _serialized(context, () => _locate(context));
  }

  @override
  Future<HistorySnapshot?> refresh(HistorySnapshot previous) {
    if (_closed) {
      return Future<HistorySnapshot?>.error(
        StateError('History reader is closed'),
      );
    }
    if (!identical(_snapshots[previous.id], previous)) {
      return Future<HistorySnapshot?>.error(
        StateError('History snapshot does not belong to this reader'),
      );
    }
    return _serialized(previous.context, () => _refresh(previous));
  }

  @override
  Future<HistoryPage?> readPage(HistoryCursor cursor) {
    if (_closed) {
      return Future<HistoryPage?>.error(StateError('History reader is closed'));
    }
    return _serialized(cursor.context, () => _readPage(cursor));
  }

  @override
  Future<NativeSessionHandle?> resumeHandle(HistoryContext context) {
    if (_closed) {
      return Future<NativeSessionHandle?>.error(
        StateError('History reader is closed'),
      );
    }
    return _serialized(context, () async {
      final source = await _locateSource(context);
      if (source != null) _sources[context] = source;
      return source?.nativeSession ?? context.nativeSession;
    });
  }

  @override
  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    _closed = true;
    await Future.wait(_tails.values.toList(growable: false));
    unawaited(_snapshotController.close());
    await _workerPool.close();
  }

  Future<HistorySnapshot?> _locate(HistoryContext context) async {
    final source = await _locateSource(context);
    if (source == null) {
      _sources.remove(context);
      _sourceRevisions.remove(context);
      _latest.remove(context);
      return null;
    }
    final bytes = await _readBytes(context, source);
    if (bytes == null) return null;
    final revision = _digest(bytes);
    final previous = _latest[context];
    if (previous != null &&
        previous.source == source &&
        _sourceRevisions[context] == revision) {
      _sources[context] = source;
      return previous;
    }

    final snapshot = await _decodeFull(context, source, bytes);
    _sources[context] = source;
    _sourceRevisions[context] = revision;
    _latest[context] = snapshot;
    _snapshots[snapshot.id] = snapshot;
    _snapshotController.add(snapshot);
    return snapshot;
  }

  Future<HistorySnapshot?> _refresh(HistorySnapshot previous) async {
    final context = previous.context;
    final source = await _locateSource(context);
    if (source == null) return null;
    final bytes = await _readBytes(context, source);
    if (bytes == null) return null;
    final revision = _digest(bytes);
    final latest = _latest[context];
    if (latest != null &&
        latest.source == source &&
        _sourceRevisions[context] == revision) {
      _sources[context] = source;
      return latest;
    }

    final HistorySnapshot snapshot;
    if (source == previous.source &&
        _registry.capability<IncrementalHistoryStrategy>(context.agentId) !=
            null) {
      final base = latest?.source == source ? latest! : previous;
      final result = await _workerPool.run(
        HistoryWorkerSpec(
          context: context,
          source: source,
          mode: HistoryReadMode.incremental,
          previous: base,
        ),
        bytes: bytes,
      );
      if (result is! HistoryEntriesResult) {
        throw StateError(
          'Incremental history worker returned ${result.runtimeType}',
        );
      }
      final incremental = result.result;
      if (incremental.revision != revision ||
          incremental.consumedBytes > bytes.length) {
        throw StateError(
          'Incremental history worker returned an invalid result',
        );
      }
      snapshot = HistorySnapshot(
        id: _snapshotIdGenerator(),
        context: context,
        source: source,
        revision: incremental.revision,
        entries: incremental.entries,
      );
    } else {
      snapshot = await _decodeFull(context, source, bytes);
    }

    final existing = _snapshots[snapshot.id];
    if (existing != null && existing != snapshot) {
      throw StateError('History snapshot id collision: ${snapshot.id}');
    }
    _sources[context] = source;
    _sourceRevisions[context] = revision;
    _latest[context] = snapshot;
    _snapshots[snapshot.id] = snapshot;
    _snapshotController.add(snapshot);
    return snapshot;
  }

  Future<HistoryPage?> _readPage(HistoryCursor cursor) async {
    final cached = _pages[cursor];
    if (cached != null) return cached;
    final snapshot = _snapshots[cursor.snapshotId];
    if (snapshot != null) {
      _validateCursor(cursor, snapshot);
      final page = paginateHistory(cursor: cursor, entries: snapshot.entries);
      _pages[cursor] = page;
      return page;
    }

    final bytes = await _readBytes(cursor.context, cursor.source);
    if (bytes == null) return null;
    if (_digest(bytes) != cursor.revision) {
      throw StateError('History cursor does not match the current revision');
    }
    final result = await _workerPool.run(
      HistoryWorkerSpec(
        context: cursor.context,
        source: cursor.source,
        mode: HistoryReadMode.page,
        cursor: cursor,
        limit: cursor.limit,
      ),
      bytes: bytes,
    );
    if (result is! HistoryPageResult) {
      throw StateError('History page worker returned ${result.runtimeType}');
    }
    final page = result.page;
    _validatePage(cursor, page);
    _pages[cursor] = page;
    return page;
  }

  Future<TranscriptSource?> _locateSource(HistoryContext context) async {
    final locator = _registry.capability<TranscriptLocator>(context.agentId);
    if (locator == null) return null;
    final fs = await _fileSystemResolver(context);
    return locator.locate(context: context, fs: fs);
  }

  Future<Uint8List?> _readBytes(
    HistoryContext context,
    TranscriptSource source,
  ) async {
    final path = source.path;
    if (path == null || path.isEmpty) {
      throw StateError('Located history source has no readable path');
    }
    final fs = await _fileSystemResolver(context);
    final stat = await fs.stat(path);
    if (!stat.exists) return null;
    if (!stat.isFile) {
      throw StateError('Located history source is not a file: $path');
    }
    final bytes = await fs.readBytes(path);
    return bytes == null ? null : Uint8List.fromList(bytes);
  }

  Future<HistorySnapshot> _decodeFull(
    HistoryContext context,
    TranscriptSource source,
    Uint8List bytes,
  ) async {
    final result = await _workerPool.run(
      HistoryWorkerSpec(
        context: context,
        source: source,
        mode: HistoryReadMode.full,
      ),
      bytes: bytes,
    );
    if (result is! HistorySnapshotResult) {
      throw StateError('Full history worker returned ${result.runtimeType}');
    }
    final snapshot = result.snapshot;
    if (snapshot.context != context || snapshot.source != source) {
      throw StateError('Full history worker returned a mismatched snapshot');
    }
    final existing = _snapshots[snapshot.id];
    if (existing != null && existing != snapshot) {
      throw StateError('History snapshot id collision: ${snapshot.id}');
    }
    return snapshot;
  }

  void _validateCursor(HistoryCursor cursor, HistorySnapshot snapshot) {
    if (cursor.context != snapshot.context ||
        cursor.source != snapshot.source ||
        cursor.snapshotId != snapshot.id ||
        cursor.revision != snapshot.revision) {
      throw StateError('History cursor does not match its cached snapshot');
    }
  }

  void _validatePage(HistoryCursor cursor, HistoryPage page) {
    if (page.snapshotId != cursor.snapshotId) {
      throw StateError('History page returned a mismatched snapshot id');
    }
    final next = page.nextCursor;
    if (next != null &&
        (next.context != cursor.context ||
            next.source != cursor.source ||
            next.snapshotId != cursor.snapshotId ||
            next.revision != cursor.revision ||
            next.offset <= cursor.offset ||
            next.limit != cursor.limit)) {
      throw StateError('History page returned an invalid next cursor');
    }
  }

  Future<T> _serialized<T>(
    HistoryContext context,
    Future<T> Function() action,
  ) {
    final previous = _tails[context] ?? Future<void>.value();
    final result = previous.then((_) => action());
    final tail = result.then<void>((_) {}, onError: (_) {});
    _tails[context] = tail;
    unawaited(
      tail.then((_) {
        if (identical(_tails[context], tail)) _tails.remove(context);
      }),
    );
    return result;
  }
}

String _digest(Uint8List bytes) => sha256.convert(bytes).toString();
