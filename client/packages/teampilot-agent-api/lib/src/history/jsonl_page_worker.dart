import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:teampilot_isolate/teampilot_isolate.dart';

import 'jsonl_decode_worker.dart';
import 'ai_history_capability.dart';
import 'jsonl_transcript_page_parser.dart';

/// Resident worker for decoding and assembling paged JSONL transcript data.
final class JsonlPageWorker {
  JsonlPageWorker._();

  static final JsonlPageWorker instance = JsonlPageWorker._();

  @visibleForTesting
  Duration idleTimeout = const Duration(seconds: 30);

  @visibleForTesting
  Duration readyTimeout = const Duration(seconds: 10);

  @visibleForTesting
  Duration requestTimeout = const Duration(seconds: 30);

  _JsonlPageResidentWorker? _worker;

  Future<AiHistoryPage?> parse({
    required String adapterId,
    required AiTranscriptLineAppend lineAppend,
    required List<JsonlTranscriptLine> lines,
    required int limit,
    required String sourceToken,
    required bool rebuilt,
  }) async {
    if (lines.isEmpty) {
      return _parser(adapterId, lineAppend).parse(
        lines: lines,
        limit: limit,
        sourceToken: sourceToken,
        rebuilt: rebuilt,
      );
    }

    final sw = Stopwatch()..start();
    var byteCount = 0;
    for (final line in lines) {
      byteCount += line.bytes.length;
    }
    final worker = _ensureWorker();
    try {
      final page = await worker.parse(
        adapterId: adapterId,
        lineAppend: lineAppend,
        lines: lines,
        limit: limit,
        sourceToken: sourceToken,
        rebuilt: rebuilt,
      );
      sw.stop();
      if (kDebugMode) {
        debugPrint(
          '[ai-history-timing] jsonl-page adapter=$adapterId '
          'lines=${lines.length} bytes=$byteCount ms=${sw.elapsedMilliseconds}',
        );
      }
      return page;
    } catch (_) {
      if (worker.isDead) _discardWorker(worker);
      rethrow;
    }
  }

  @visibleForTesting
  bool get debugHasResidentWorker => _worker != null;

  /// Installs a worker which never announces readiness for timeout tests.
  @visibleForTesting
  void debugInstallZombieWorker() {
    _discardWorker();
    _worker = _JsonlPageResidentWorker.zombie(readyTimeout: readyTimeout);
  }

  @visibleForTesting
  void dispose() {
    _discardWorker();
  }

  _JsonlPageResidentWorker _ensureWorker() {
    final existing = _worker;
    if (existing != null && !existing.isDead) return existing;
    existing?.close();
    return _worker = _JsonlPageResidentWorker(
      idleTimeout: idleTimeout,
      readyTimeout: readyTimeout,
      requestTimeout: requestTimeout,
    );
  }

  void _discardWorker([_JsonlPageResidentWorker? expected]) {
    final worker = _worker;
    if (worker == null || (expected != null && !identical(worker, expected))) {
      return;
    }
    _worker = null;
    worker.close();
  }
}

JsonlTranscriptPageParser _parser(
  String adapterId,
  AiTranscriptLineAppend lineAppend,
) => JsonlTranscriptPageParser(
  lineAppend: lineAppend,
  fallbackPrefix: adapterId,
);

final class _JsonlPageResidentWorker {
  _JsonlPageResidentWorker({
    required this.idleTimeout,
    required this.readyTimeout,
    required this.requestTimeout,
  }) {
    _launch();
  }

  _JsonlPageResidentWorker.zombie({required this.readyTimeout})
    : idleTimeout = Duration.zero,
      requestTimeout = const Duration(seconds: 30);

  final Duration idleTimeout;
  final Duration readyTimeout;
  final Duration requestTimeout;

  final _ready = Completer<WorkerRpcClient>();
  WorkerHandle? _handle;
  WorkerRpcClient? _rpc;
  var _failed = false;
  var _closed = false;

  bool get isDead => _failed || _closed;

  Future<void> _launch() async {
    try {
      final handle = await IsolateWorkerLauncher(startupTimeout: readyTimeout)
          .spawn<_JsonlPageStart>(
            debugName: 'session-history-page-parser',
            main: _jsonlPageWorkerMain,
            start: _JsonlPageStart(
              idleTimeoutMillis: idleTimeout.inMilliseconds,
            ),
          );
      if (isDead) {
        unawaited(handle.kill());
        return;
      }
      _handle = handle;
      final rpc = WorkerRpcClient(
        handle,
        requestTimeout: requestTimeout,
        onFailure: _fail,
      );
      _rpc = rpc;
      if (!_ready.isCompleted) _ready.complete(rpc);
    } on Object catch (error, stackTrace) {
      _fail(error, stackTrace);
    }
  }

  Future<AiHistoryPage?> parse({
    required String adapterId,
    required AiTranscriptLineAppend lineAppend,
    required List<JsonlTranscriptLine> lines,
    required int limit,
    required String sourceToken,
    required bool rebuilt,
  }) async {
    if (isDead) {
      throw StateError('session-history-page worker is unavailable');
    }
    final rpc = await _waitReady();
    if (isDead) {
      throw StateError('session-history-page worker is unavailable');
    }

    return rpc.call<AiHistoryPage?>(
      _JsonlPageRequest(
        adapterId: adapterId,
        lineAppend: lineAppend,
        lines: [
          for (final line in lines)
            _JsonlPageLineTransfer(
              offset: line.offset,
              bytes: TransferableTypedData.fromList([
                Uint8List.fromList(line.bytes),
              ]),
            ),
        ],
        limit: limit,
        sourceToken: sourceToken,
        rebuilt: rebuilt,
      ),
    );
  }

  Future<WorkerRpcClient> _waitReady() {
    return _ready.future.timeout(
      readyTimeout,
      onTimeout: () {
        final error = TimeoutException(
          'session-history-page worker did not become ready',
          readyTimeout,
        );
        _fail(error, StackTrace.current);
        throw error;
      },
    );
  }

  void _fail(Object error, StackTrace stackTrace) {
    if (_failed) return;
    _failed = true;
    if (!_ready.isCompleted) _ready.completeError(error, stackTrace);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    final rpc = _rpc;
    final handle = _handle;
    _rpc = null;
    _handle = null;
    rpc?.dispose();
    _fail(
      StateError('session-history-page worker disposed'),
      StackTrace.current,
    );
    if (handle != null) unawaited(handle.kill());
  }
}

final class _JsonlPageLineTransfer {
  const _JsonlPageLineTransfer({required this.offset, required this.bytes});

  final int offset;
  final TransferableTypedData bytes;

  JsonlTranscriptLine materialize(Map<String, dynamic>? event) =>
      JsonlTranscriptLine(
        offset: offset,
        bytes: bytes.materialize().asUint8List(),
        decodedEvent: event,
      );
}

final class _JsonlPageStart {
  const _JsonlPageStart({required this.idleTimeoutMillis});

  final int idleTimeoutMillis;
}

final class _JsonlPageRequest {
  const _JsonlPageRequest({
    required this.adapterId,
    required this.lineAppend,
    required this.lines,
    required this.limit,
    required this.sourceToken,
    required this.rebuilt,
  });

  final String adapterId;
  final AiTranscriptLineAppend lineAppend;
  final List<_JsonlPageLineTransfer> lines;
  final int limit;
  final String sourceToken;
  final bool rebuilt;
}

@pragma('vm:entry-point')
void _jsonlPageWorkerMain(WorkerBootstrap<_JsonlPageStart> bootstrap) {
  final host = WorkerHost.start(bootstrap.hostPort);
  Timer? idleTimer;
  var exited = false;

  void exit() {
    if (exited) return;
    exited = true;
    idleTimer?.cancel();
    host.dispose();
  }

  void armIdleTimer() {
    idleTimer?.cancel();
    idleTimer = Timer(
      Duration(milliseconds: bootstrap.start.idleTimeoutMillis),
      exit,
    );
  }

  armIdleTimer();
  WorkerRpcHost.start(
    host,
    handle: (Object? payload) {
      final request = payload as _JsonlPageRequest;
      idleTimer?.cancel();
      try {
        final rawLines = [
          for (final line in request.lines) line.materialize(null),
        ];
        final events = decodeJsonlLinesSync([
          for (final line in rawLines) line.bytes,
        ]);
        final lines = [
          for (var i = 0; i < rawLines.length; i++)
            JsonlTranscriptLine(
              offset: rawLines[i].offset,
              bytes: rawLines[i].bytes,
              decodedEvent: events[i],
            ),
        ];
        return _parser(request.adapterId, request.lineAppend).parse(
          lines: lines,
          limit: request.limit,
          sourceToken: request.sourceToken,
          rebuilt: request.rebuilt,
        );
      } finally {
        if (!exited) armIdleTimer();
      }
    },
  );
}
