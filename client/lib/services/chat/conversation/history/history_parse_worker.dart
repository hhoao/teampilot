import 'dart:async';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:meta/meta.dart';
import 'package:teampilot_isolate/teampilot_isolate.dart';

import '../../../cli/agent_capability_catalog.dart';

import 'history_isolate_transport.dart';
import 'history_parse_worker_adapters.dart';

/// Result returned by a worker-safe transcript parse and optional enrichment.
final class HistoryParseResult {
  const HistoryParseResult({
    required this.messages,
    this.indexSnapshot,
    this.parseTime = Duration.zero,
    this.enrichTime = Duration.zero,
  });

  final List<AiMessage> messages;
  final Object? indexSnapshot;
  final Duration parseTime;
  final Duration enrichTime;
}

/// Boundary for transcript parsing performed away from the caller isolate.
abstract interface class HistoryParseExecutor {
  Future<HistoryParseResult> parse({
    required String adapterId,
    required AiTranscriptBundle bundle,
    String? workerEnricherId,
    String? sourceToken,
    String? rootTranscriptPath,
  });

  Future<void> dispose();
}

/// A lazily spawned transcript parser retained until it becomes idle.
///
/// Worker failures are deliberately returned to the caller. Parsing on the
/// caller isolate would reintroduce the UI stalls this worker prevents.
final class HistoryParseWorker implements HistoryParseExecutor {
  HistoryParseWorker({
    required AgentExecutionCapabilities registry,
    @visibleForTesting this.idleTimeout = const Duration(seconds: 30),
    @visibleForTesting this.readyTimeout = const Duration(seconds: 10),
    @visibleForTesting this.requestTimeout = const Duration(seconds: 30),
    @visibleForTesting this.queueTimeout = const Duration(minutes: 5),
    @visibleForTesting
    this.debugBehavior = HistoryParseWorkerDebugBehavior.normal,
    WorkerLauncher? launcher,
  }) : _capabilities = HistoryParseWorkerCapabilities.fromRegistry(registry),
       _launcher = launcher;

  final HistoryParseWorkerCapabilities _capabilities;
  final WorkerLauncher? _launcher;

  @visibleForTesting
  final Duration idleTimeout;

  @visibleForTesting
  final Duration readyTimeout;

  @visibleForTesting
  final Duration requestTimeout;

  @visibleForTesting
  final Duration queueTimeout;

  @visibleForTesting
  final HistoryParseWorkerDebugBehavior debugBehavior;

  _HistoryParseResidentWorker? _worker;
  var _spawnCount = 0;

  @visibleForTesting
  int get debugSpawnCount => _spawnCount;

  @visibleForTesting
  bool get debugHasResidentWorker => _worker != null;

  @override
  Future<HistoryParseResult> parse({
    required String adapterId,
    required AiTranscriptBundle bundle,
    String? workerEnricherId,
    String? sourceToken,
    String? rootTranscriptPath,
  }) async {
    final worker = _ensureWorker();
    try {
      return await worker.parse(
        adapterId: adapterId,
        bundle: bundle,
        workerEnricherId: workerEnricherId,
        sourceToken: sourceToken,
        rootTranscriptPath: rootTranscriptPath,
      );
    } catch (_) {
      if (worker.isDead) {
        _discardWorker(worker);
      }
      rethrow;
    }
  }

  _HistoryParseResidentWorker _ensureWorker() {
    final existing = _worker;
    if (existing != null && !existing.isDead) return existing;

    _spawnCount += 1;
    late final _HistoryParseResidentWorker worker;
    worker = _HistoryParseResidentWorker(
      _capabilities,
      idleTimeout,
      debugBehavior: debugBehavior,
      readyTimeout: readyTimeout,
      requestTimeout: requestTimeout,
      queueTimeout: queueTimeout,
      launcher: _launcher,
      onTerminal: () => _discardWorker(worker),
    );
    return _worker = worker;
  }

  void _discardWorker([_HistoryParseResidentWorker? expected]) {
    final worker = _worker;
    if (worker == null || (expected != null && !identical(worker, expected))) {
      return;
    }
    _worker = null;
    worker.close();
  }

  /// Installs a worker which never announces readiness.
  @visibleForTesting
  void debugInstallZombieWorker() {
    _discardWorker();
    late final _HistoryParseResidentWorker worker;
    worker = _HistoryParseResidentWorker.zombie(
      readyTimeout: readyTimeout,
      onTerminal: () => _discardWorker(worker),
    );
    _worker = worker;
  }

  @visibleForTesting
  Future<void> debugWaitForPendingRequest() {
    final worker = _worker;
    if (worker == null) {
      throw StateError('session-history-parser worker is unavailable');
    }
    return worker.debugWaitForPendingRequest();
  }

  @visibleForTesting
  Future<void> debugTriggerIsolateError() =>
      _debugTrigger(_HistoryParseDebugCommandKind.isolateError);

  @visibleForTesting
  Future<void> debugTriggerIsolateExit() =>
      _debugTrigger(_HistoryParseDebugCommandKind.exit);

  Future<void> _debugTrigger(_HistoryParseDebugCommandKind kind) {
    final worker = _worker;
    if (worker == null) {
      throw StateError('session-history-parser worker is unavailable');
    }
    return worker.debugTrigger(kind);
  }

  @override
  Future<void> dispose() async {
    _discardWorker();
  }
}

@visibleForTesting
enum HistoryParseWorkerDebugBehavior {
  normal,
  stallRequests,
  delayFirstResponse,
}

final class _HistoryParseResidentWorker {
  _HistoryParseResidentWorker(
    this._capabilities,
    this.idleTimeout, {
    required this.debugBehavior,
    required this.readyTimeout,
    required this.requestTimeout,
    required this.queueTimeout,
    required this.onTerminal,
    WorkerLauncher? launcher,
  }) : _launcher =
           launcher ?? IsolateWorkerLauncher(startupTimeout: readyTimeout) {
    _launch();
  }

  _HistoryParseResidentWorker.zombie({
    required this.readyTimeout,
    required this.onTerminal,
  }) : idleTimeout = Duration.zero,
       debugBehavior = HistoryParseWorkerDebugBehavior.normal,
       requestTimeout = const Duration(seconds: 30),
       queueTimeout = const Duration(minutes: 5),
       _launcher = null;

  late final HistoryParseWorkerCapabilities _capabilities;
  final Duration idleTimeout;
  final Duration readyTimeout;
  final Duration requestTimeout;
  final Duration queueTimeout;
  final HistoryParseWorkerDebugBehavior debugBehavior;
  final void Function() onTerminal;
  final WorkerLauncher? _launcher;

  final _ready = Completer<WorkerRpcClient>();
  WorkerHandle? _handle;
  WorkerRpcClient? _rpc;
  var _failed = false;
  var _closed = false;

  bool get isDead => _failed || _closed;

  Future<void> _launch() async {
    try {
      final handle = await _launcher!.spawn<_HistoryParseStart>(
        debugName: 'session-history-parser',
        main: _historyParseWorkerMain,
        start: _HistoryParseStart(
          capabilities: _capabilities,
          idleTimeoutMillis: idleTimeout.inMilliseconds,
          debugBehavior: debugBehavior,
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
        queueTimeout: queueTimeout,
        onFailure: _fail,
      );
      _rpc = rpc;
      if (!_ready.isCompleted) _ready.complete(rpc);
    } on Object catch (error, stackTrace) {
      _fail(error, stackTrace);
    }
  }

  Future<HistoryParseResult> parse({
    required String adapterId,
    required AiTranscriptBundle bundle,
    required String? workerEnricherId,
    required String? sourceToken,
    required String? rootTranscriptPath,
  }) async {
    if (isDead) {
      throw StateError('session-history-parser worker is unavailable');
    }

    final rpc = await _waitReady(readyTimeout);
    if (isDead) {
      throw StateError('session-history-parser worker is unavailable');
    }

    return rpc.call<HistoryParseResult>(
      _HistoryParseRequest(
        adapterId: adapterId,
        bundle: HistoryTransferBundle.fromBundle(bundle),
        workerEnricherId: workerEnricherId,
        sourceToken: sourceToken,
        rootTranscriptPath: rootTranscriptPath,
      ),
    );
  }

  Future<WorkerRpcClient> _waitReady(Duration timeout) {
    return _ready.future.timeout(
      timeout,
      onTimeout: () {
        final error = TimeoutException(
          'session-history-parser worker did not become ready',
          timeout,
        );
        _fail(error, StackTrace.current);
        throw error;
      },
    );
  }

  Future<void> debugWaitForPendingRequest() async {
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (true) {
      final rpc = _rpc;
      if (rpc != null && rpc.pendingCount > 0) return;
      if (isDead) {
        throw StateError('session-history-parser worker is unavailable');
      }
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('session-history-parser request was not dispatched');
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<void> debugTrigger(_HistoryParseDebugCommandKind kind) async {
    final rpc = await _waitReady(readyTimeout);
    rpc.handle.commands.send(_HistoryParseDebugCommand(kind));
  }

  void _fail(Object error, StackTrace stackTrace) {
    if (_failed) return;
    _failed = true;
    onTerminal();
    if (!_ready.isCompleted) {
      _ready.completeError(error, stackTrace);
    }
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
      StateError('session-history-parser worker disposed'),
      StackTrace.current,
    );
    if (handle != null) unawaited(handle.kill());
  }
}

final class _HistoryParseStart {
  const _HistoryParseStart({
    required this.capabilities,
    required this.idleTimeoutMillis,
    required this.debugBehavior,
  });

  final HistoryParseWorkerCapabilities capabilities;
  final int idleTimeoutMillis;
  final HistoryParseWorkerDebugBehavior debugBehavior;
}

final class _HistoryParseRequest {
  const _HistoryParseRequest({
    required this.adapterId,
    required this.bundle,
    this.workerEnricherId,
    this.sourceToken,
    this.rootTranscriptPath,
  });

  final String adapterId;
  final HistoryTransferBundle bundle;
  final String? workerEnricherId;
  final String? sourceToken;
  final String? rootTranscriptPath;
}

enum _HistoryParseDebugCommandKind { isolateError, exit }

final class _HistoryParseDebugCommand {
  const _HistoryParseDebugCommand(this.kind);

  final _HistoryParseDebugCommandKind kind;
}

@pragma('vm:entry-point')
void _historyParseWorkerMain(WorkerBootstrap<_HistoryParseStart> bootstrap) {
  final host = WorkerHost.start(bootstrap.hostPort);
  final start = bootstrap.start;
  Timer? idleTimer;
  var exited = false;
  var firstRequest = true;

  void exit() {
    if (exited) return;
    exited = true;
    idleTimer?.cancel();
    host.dispose();
  }

  void armIdleTimer() {
    idleTimer?.cancel();
    idleTimer = Timer(Duration(milliseconds: start.idleTimeoutMillis), exit);
  }

  armIdleTimer();
  WorkerRpcHost.start(
    host,
    handle: (Object? payload) async {
      final request = payload as _HistoryParseRequest;
      idleTimer?.cancel();
      try {
        if (start.debugBehavior ==
            HistoryParseWorkerDebugBehavior.stallRequests) {
          return await Completer<HistoryParseResult>().future;
        }
        if (start.debugBehavior ==
                HistoryParseWorkerDebugBehavior.delayFirstResponse &&
            firstRequest) {
          firstRequest = false;
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        return await parseHistoryBundleInWorker(
          capabilities: start.capabilities,
          adapterId: request.adapterId,
          bundle: request.bundle.materialize(),
          workerEnricherId: request.workerEnricherId,
          sourceToken: request.sourceToken,
          rootTranscriptPath: request.rootTranscriptPath,
        );
      } finally {
        if (!exited) armIdleTimer();
      }
    },
    onControl: (Object? message) {
      if (message is! _HistoryParseDebugCommand) return;
      switch (message.kind) {
        case _HistoryParseDebugCommandKind.isolateError:
          throw StateError('debug session-history-parser isolate error');
        case _HistoryParseDebugCommandKind.exit:
          exit();
      }
    },
  );
}
