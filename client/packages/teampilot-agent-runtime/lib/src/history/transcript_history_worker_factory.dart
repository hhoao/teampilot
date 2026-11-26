import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'history_pagination.dart';

final class TranscriptHistoryWorkerFactory implements HistoryWorkerFactory {
  TranscriptHistoryWorkerFactory({
    required TranscriptDecoder decoder,
    IncrementalHistoryStrategy? incrementalStrategy,
    required String Function() snapshotIdGenerator,
  }) : _decoder = decoder,
       _incrementalStrategy = incrementalStrategy,
       _snapshotIdGenerator = snapshotIdGenerator;

  final TranscriptDecoder _decoder;
  final IncrementalHistoryStrategy? _incrementalStrategy;
  final String Function() _snapshotIdGenerator;

  @override
  HistoryWorker create(HistoryWorkerSpec spec) =>
      _TranscriptHistoryWorker(this, spec);
}

final class _TranscriptHistoryWorker implements HistoryWorker {
  _TranscriptHistoryWorker(this._factory, this._spec);

  final TranscriptHistoryWorkerFactory _factory;
  final HistoryWorkerSpec _spec;

  @override
  Future<HistoryWorkerResult> run(HistoryWorkerRequest request) async {
    final bytes = Uint8List.fromList(request.bytes);
    switch (_spec.mode) {
      case HistoryReadMode.full:
        final entries = await _factory._decoder.decode(
          context: _spec.context,
          source: _spec.source,
          bytes: bytes,
        );
        return HistorySnapshotResult(
          HistorySnapshot(
            id: _factory._snapshotIdGenerator(),
            context: _spec.context,
            source: _spec.source,
            revision: _revision(bytes),
            entries: entries,
          ),
        );
      case HistoryReadMode.page:
        final cursor = _spec.cursor!;
        final entries = await _factory._decoder.decode(
          context: _spec.context,
          source: _spec.source,
          bytes: bytes,
        );
        return HistoryPageResult(
          paginateHistory(cursor: cursor, entries: entries),
        );
      case HistoryReadMode.incremental:
        final previous = _spec.previous!;
        final strategy = _factory._incrementalStrategy;
        if (strategy == null) {
          final entries = await _factory._decoder.decode(
            context: _spec.context,
            source: _spec.source,
            bytes: bytes,
          );
          return HistoryEntriesResult(
            HistoryIncrementalResult(
              revision: _revision(bytes),
              entries: entries,
              consumedBytes: bytes.length,
            ),
          );
        }
        final incremental = await strategy.refresh(
          context: _spec.context,
          source: _spec.source,
          previous: previous,
          bytes: bytes,
        );
        if (incremental != null) {
          if (incremental.revision.isEmpty) {
            throw StateError('Incremental history revision must not be empty');
          }
          if (incremental.consumedBytes > bytes.length) {
            throw StateError('Incremental history consumed too many bytes');
          }
          return HistoryEntriesResult(incremental);
        }
        final entries = await _factory._decoder.decode(
          context: _spec.context,
          source: _spec.source,
          bytes: bytes,
        );
        return HistoryEntriesResult(
          HistoryIncrementalResult(
            revision: _revision(bytes),
            entries: entries,
            consumedBytes: bytes.length,
          ),
        );
    }
  }

  @override
  void cancel() {}

  @override
  Future<void> close() async {}
}

String _revision(Uint8List bytes) => sha256.convert(bytes).toString();
