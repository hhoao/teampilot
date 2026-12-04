import 'dart:async';

import 'package:ai_message_core/ai_message_core.dart';
import 'package:teampilot_isolate/teampilot_isolate.dart';

import 'session_transcript_doc.dart';

/// Parses a transcript and projects it into a [SessionTranscriptDoc] on a
/// background isolate.
///
/// Decoding a large JSONL transcript is the expensive half of warming the
/// session content index (the projection itself is cheap). The worker keeps the
/// parse off the UI isolate and ships back only the projected searchable text —
/// never the message graph.
///
/// One long-lived worker serves a [WorkspaceSessionContentIndex], so warming
/// hundreds of seats pays the isolate spawn once. CLI transcript adapters are
/// stateless `const` objects; when one cannot cross the isolate boundary (a fake
/// capturing a closure in tests, say) [build] throws and the caller falls back
/// to parsing locally.
class IsolatedTranscriptDoc {
  IsolatedTranscriptDoc({WorkerLauncher? launcher})
    : _launcher = launcher ?? const IsolateWorkerLauncher();

  final WorkerLauncher _launcher;
  WorkerHandle? _handle;
  WorkerRpcClient? _rpc;
  Future<WorkerRpcClient>? _starting;
  var _generation = 0;

  /// How long a single parse may take before the worker is considered wedged.
  /// Generous: a huge transcript legitimately needs seconds.
  static const parseTimeout = Duration(seconds: 30);

  /// Parses [bundle] with [adapter] on the worker and returns the projected
  /// doc. Throws when the worker cannot run the parse (caller falls back).
  Future<SessionTranscriptDoc> build(
    AiTranscriptAdapter adapter,
    AiTranscriptBundle bundle,
  ) async {
    final rpc = await _ensureStarted();
    try {
      return await rpc.call<SessionTranscriptDoc>(
        _TranscriptBuildRequest(adapter, bundle),
        timeout: parseTimeout,
      );
    } on TimeoutException {
      // The worker is wedged (or the message was dropped): kill it so the next
      // warm starts clean, and let the caller parse locally.
      dispose(kill: true);
      rethrow;
    }
  }

  /// Tears the worker down. In-flight parses fail rather than hang.
  ///
  /// [kill] is for a wedged worker that will never read the close request.
  void dispose({bool kill = false}) {
    _generation += 1;
    final handle = _handle;
    final rpc = _rpc;
    _handle = null;
    _rpc = null;
    _starting = null;
    rpc?.dispose();
    if (handle == null) return;
    if (kill) {
      unawaited(handle.kill());
      return;
    }
    handle.commands.send(const _TranscriptCloseRequest());
    unawaited(handle.release());
  }

  Future<WorkerRpcClient> _ensureStarted() {
    final existing = _rpc;
    if (existing != null && !existing.isDead) return Future.value(existing);
    return _starting ??= _startWorker();
  }

  Future<WorkerRpcClient> _startWorker() async {
    final generation = _generation;
    try {
      final handle = await _launcher.spawn<_TranscriptStart>(
        debugName: 'transcript-doc-worker',
        main: _transcriptWorkerMain,
        start: const _TranscriptStart(),
      );
      if (generation != _generation) {
        unawaited(handle.kill());
        throw StateError('transcript worker was released');
      }
      final rpc = WorkerRpcClient(handle, serial: false);
      _handle = handle;
      _rpc = rpc;
      return rpc;
    } finally {
      if (generation == _generation) _starting = null;
    }
  }
}

final class _TranscriptStart {
  const _TranscriptStart();
}

final class _TranscriptBuildRequest {
  const _TranscriptBuildRequest(this.adapter, this.bundle);

  final AiTranscriptAdapter adapter;
  final AiTranscriptBundle bundle;
}

final class _TranscriptCloseRequest {
  const _TranscriptCloseRequest();
}

@pragma('vm:entry-point')
void _transcriptWorkerMain(WorkerBootstrap<_TranscriptStart> bootstrap) {
  final host = WorkerHost.start(bootstrap.hostPort);
  WorkerRpcHost.start(
    host,
    serial: false,
    handle: (Object? payload) async {
      final request = payload as _TranscriptBuildRequest;
      final messages = await request.adapter.parse(request.bundle);
      return buildTranscriptDoc(messages);
    },
    onControl: (Object? message) {
      if (message is _TranscriptCloseRequest) host.dispose();
    },
  );
}
