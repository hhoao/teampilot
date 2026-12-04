import 'dart:async';

import 'long_lived.dart';

/// Host → worker request envelope carrying a correlation id.
final class WorkerRpcRequest {
  const WorkerRpcRequest(this.id, this.payload);

  final int id;
  final Object? payload;
}

/// Worker → host success reply.
final class WorkerRpcReply {
  const WorkerRpcReply(this.id, this.payload);

  final int id;
  final Object? payload;
}

/// Worker → host failure reply. [error] is the object the handler threw.
final class WorkerRpcFailure {
  const WorkerRpcFailure(this.id, this.error, this.stackTrace);

  final int id;
  final Object error;
  final StackTrace? stackTrace;
}

/// Worker-side handler for one request payload.
typedef WorkerRpcHandler = FutureOr<Object?> Function(Object? payload);

/// Host-side request/response client over a [WorkerHandle].
///
/// Takes over the handle's [WorkerHandle.events] subscription: RPC replies are
/// matched by id, everything else is forwarded to [onEvent]. Call [dispose]
/// before tearing the handle down so pending calls fail instead of hanging.
///
/// [onFailure] is invoked once when the worker becomes unusable (isolate
/// error, exit, queue timeout, or request timeout) so the owner can discard
/// and respawn it.
final class WorkerRpcClient {
  WorkerRpcClient(
    this.handle, {
    this.serial = true,
    this.requestTimeout,
    this.queueTimeout,
    this.onFailure,
    this.onEvent,
  }) {
    _subscription = handle.events.listen(
      _onEvent,
      onError: (Object error, StackTrace stackTrace) =>
          _fail(error, stackTrace),
      onDone: () => _fail(StateError('worker exited'), StackTrace.current),
    );
  }

  final WorkerHandle handle;

  /// When true, only one call is in flight at a time and later calls queue
  /// behind it. Replies are correlated by id either way.
  final bool serial;

  /// Default per-call timeout. A call may override it; null means no timeout
  /// (the worker is expected to answer for as long as it is alive).
  final Duration? requestTimeout;

  /// How long a call may wait for the previous serial call to finish.
  final Duration? queueTimeout;

  /// Called once when the worker becomes unusable.
  final void Function(Object error, StackTrace stackTrace)? onFailure;

  /// Receives worker messages that are not RPC replies.
  final void Function(Object? message)? onEvent;

  final Map<int, Completer<Object?>> _pending = {};
  late final StreamSubscription<Object?> _subscription;
  var _nextId = 0;
  Future<void> _tail = Future<void>.value();
  var _failed = false;
  var _disposed = false;

  bool get isDead => _failed || _disposed;

  /// Diagnostics: calls currently awaiting a reply.
  int get pendingCount => _pending.length;

  /// Sends [payload] and returns the reply payload.
  Future<R> call<R>(Object? payload, {Duration? timeout}) async {
    if (isDead) throw StateError('worker rpc client is closed');
    if (!serial) return _send<R>(payload, timeout);

    final previous = _tail;
    final turn = Completer<void>();
    _tail = previous.catchError((Object _) {}).then((_) => turn.future);
    try {
      await previous.timeout(
        queueTimeout ?? const Duration(minutes: 5),
        onTimeout: () {
          final error = TimeoutException(
            'worker rpc queue timed out',
            queueTimeout,
          );
          _fail(error, StackTrace.current);
          throw error;
        },
      );
      if (isDead) throw StateError('worker rpc client is closed');
      return await _send<R>(payload, timeout);
    } finally {
      if (!turn.isCompleted) turn.complete();
    }
  }

  /// Fails pending calls and stops listening. Does not touch the handle.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_subscription.cancel());
    _completePending(
      StateError('worker rpc client disposed'),
      StackTrace.current,
    );
  }

  Future<R> _send<R>(Object? payload, Duration? timeout) async {
    final id = _nextId++;
    final completer = Completer<Object?>();
    _pending[id] = completer;
    try {
      handle.commands.send(WorkerRpcRequest(id, payload));
    } on Object catch (error, stackTrace) {
      _pending.remove(id);
      _fail(error, stackTrace);
      rethrow;
    }

    final effectiveTimeout = timeout ?? requestTimeout;
    try {
      final reply = effectiveTimeout == null
          ? await completer.future
          : await completer.future.timeout(effectiveTimeout);
      return reply as R;
    } on TimeoutException {
      _pending.remove(id);
      final error = TimeoutException(
        'worker rpc request timed out',
        effectiveTimeout,
      );
      _fail(error, StackTrace.current);
      throw error;
    }
  }

  void _onEvent(Object? message) {
    switch (message) {
      case WorkerRpcReply(:final id, :final payload):
        final completer = _pending.remove(id);
        if (completer != null && !completer.isCompleted) {
          completer.complete(payload);
        }
      case WorkerRpcFailure(:final id, :final error, :final stackTrace):
        final completer = _pending.remove(id);
        if (completer != null && !completer.isCompleted) {
          completer.completeError(error, stackTrace ?? StackTrace.current);
        }
      default:
        onEvent?.call(message);
    }
  }

  void _fail(Object error, StackTrace stackTrace) {
    if (_failed) return;
    _failed = true;
    // Fail callers first: onFailure may synchronously tear the handle down,
    // and pending calls should see the original failure, not the teardown.
    _completePending(error, stackTrace);
    onFailure?.call(error, stackTrace);
  }

  void _completePending(Object error, StackTrace stackTrace) {
    final pending = _pending.values.toList();
    _pending.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) completer.completeError(error, stackTrace);
    }
  }
}

/// Worker-side request loop over a [WorkerHost].
///
/// RPC envelopes are dispatched to [handle]; every other message goes to
/// [onControl] (domain shutdown and debug commands).
final class WorkerRpcHost {
  WorkerRpcHost._(this._host, this._handle, this._onControl, this._serial) {
    _host.control.listen(_onMessage);
  }

  static WorkerRpcHost start(
    WorkerHost host, {
    required WorkerRpcHandler handle,
    void Function(Object? message)? onControl,
    bool serial = true,
  }) => WorkerRpcHost._(host, handle, onControl, serial);

  final WorkerHost _host;
  final WorkerRpcHandler _handle;
  final void Function(Object? message)? _onControl;
  final bool _serial;
  Future<void> _tail = Future<void>.value();
  var _disposed = false;

  void _onMessage(Object? message) {
    if (message is WorkerRpcRequest) {
      if (_serial) {
        _tail = _tail.then((_) => _run(message));
      } else {
        unawaited(_run(message));
      }
      return;
    }
    _onControl?.call(message);
  }

  Future<void> _run(WorkerRpcRequest request) async {
    if (_disposed) return;
    Object? result;
    try {
      result = await _handle(request.payload);
    } on Object catch (error, stackTrace) {
      if (!_disposed) {
        _host.send(WorkerRpcFailure(request.id, error, stackTrace));
      }
      return;
    }
    if (!_disposed) _host.send(WorkerRpcReply(request.id, result));
  }

  /// Stops dispatching and closes the worker's command port.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _host.dispose();
  }
}
