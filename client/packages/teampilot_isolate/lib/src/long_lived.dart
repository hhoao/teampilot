import 'dart:async';
import 'dart:isolate';

/// Payload handed to a spawned worker isolate.
///
/// [TStart] is copied into the worker, so it must not hold native resources,
/// open ports, or closures that capture unsendable state.
final class WorkerBootstrap<TStart> {
  const WorkerBootstrap({required this.start, required this.hostPort});

  /// Caller payload (a profile id, a root path, options, ...).
  final TStart start;

  /// Worker → host port. The ready handshake and every event go through it.
  final SendPort hostPort;
}

/// Worker entry point.
///
/// Must be a top-level or static function annotated with
/// `@pragma('vm:entry-point')` so the isolate can resolve it.
typedef WorkerMain<TStart> = void Function(WorkerBootstrap<TStart> bootstrap);

/// Thrown when a worker does not complete the ready handshake.
final class WorkerStartupException implements Exception {
  const WorkerStartupException(this.message);

  final String message;

  @override
  String toString() => 'WorkerStartupException: $message';
}

/// Host-side handle to one running worker.
abstract interface class WorkerHandle {
  /// Diagnostics only: an [Isolate] in production, a placeholder in tests.
  Object get identity;

  /// Command port. Available once [WorkerLauncher.spawn] returns, which only
  /// happens after the worker completed the ready handshake.
  SendPort get commands;

  /// Worker → host events. Closes when the worker exits.
  Stream<Object?> get events;

  /// Completes when the worker isolate exits, normally or by error.
  Future<void> get exited;

  /// Graceful close: waits for [exited] up to the launcher's shutdown timeout,
  /// then kills the isolate. The worker-specific shutdown request must be sent
  /// by the caller before calling this.
  ///
  /// Safe to call more than once; later calls return the same future.
  Future<void> close();

  /// Releases host-side plumbing without waiting for the worker to exit and
  /// without killing it. Use this for workers that exit on their own after a
  /// protocol-level shutdown or cancellation, where an outside kill would
  /// leak native resources.
  ///
  /// Shares the same teardown as [close]: whichever is called first wins.
  Future<void> release();

  /// Immediate teardown: kills the worker now, then detaches. Use this for
  /// workers that hold no native resources which need a cooperative shutdown,
  /// or that are already wedged.
  ///
  /// Shares the same teardown as [close]: whichever is called first wins.
  Future<void> kill();
}

/// Spawns workers. Production uses a real isolate; tests use
/// [DirectWorkerLauncher] to run the worker in-process.
abstract interface class WorkerLauncher {
  Future<WorkerHandle> spawn<TStart>({
    required String debugName,
    required WorkerMain<TStart> main,
    required TStart start,
  });
}

/// Production launcher: one dedicated named isolate per worker.
final class IsolateWorkerLauncher implements WorkerLauncher {
  const IsolateWorkerLauncher({
    this.startupTimeout = const Duration(seconds: 5),
    this.shutdownTimeout = const Duration(seconds: 5),
  });

  final Duration startupTimeout;
  final Duration shutdownTimeout;

  @override
  Future<WorkerHandle> spawn<TStart>({
    required String debugName,
    required WorkerMain<TStart> main,
    required TStart start,
  }) async {
    final events = ReceivePort();
    final errors = ReceivePort();
    final outbound = StreamController<Object?>();
    final commandPort = Completer<SendPort>();
    final exited = Completer<void>();
    final startupFailure = Completer<Object>();

    final subscription = events.listen((Object? message) {
      if (message == _workerExitedSignal) {
        if (!commandPort.isCompleted && !startupFailure.isCompleted) {
          startupFailure.complete(
            const WorkerStartupException(
              'worker exited before completing the ready handshake',
            ),
          );
        }
        if (!exited.isCompleted) exited.complete();
        unawaited(outbound.close());
        return;
      }
      final port = _readyCommandPort(message);
      if (port != null && !commandPort.isCompleted) {
        commandPort.complete(port);
        return;
      }
      if (!outbound.isClosed) outbound.add(message);
    });

    final errorSubscription = errors.listen((Object? message) {
      final (error, stackTrace) = _splitWorkerError(message);
      if (!commandPort.isCompleted) {
        if (!startupFailure.isCompleted) {
          startupFailure.complete(
            WorkerStartupException('worker failed before ready: $error'),
          );
        }
      } else if (!outbound.isClosed) {
        outbound.addError(error, stackTrace);
      }
    });

    Isolate? isolate;
    try {
      isolate = await Isolate.spawn<WorkerBootstrap<TStart>>(
        main,
        WorkerBootstrap<TStart>(start: start, hostPort: events.sendPort),
        debugName: debugName,
      );
      isolate.addErrorListener(errors.sendPort);
      isolate.addOnExitListener(events.sendPort, response: _workerExitedSignal);

      final commands = await _awaitReady(
        ready: commandPort.future,
        failure: startupFailure.future,
        startupTimeout: startupTimeout,
      );
      return _IsolateWorkerHandle(
        identity: isolate,
        commands: commands,
        events: outbound.stream,
        exited: exited.future,
        onClose: () => _teardown(
          mode: _TeardownMode.graceful,
          isolate: isolate!,
          events: events,
          errors: errors,
          outbound: outbound,
          subscription: subscription,
          errorSubscription: errorSubscription,
          exited: exited,
          shutdownTimeout: shutdownTimeout,
        ),
        onRelease: () => _teardown(
          mode: _TeardownMode.detach,
          isolate: isolate!,
          events: events,
          errors: errors,
          outbound: outbound,
          subscription: subscription,
          errorSubscription: errorSubscription,
          exited: exited,
          shutdownTimeout: shutdownTimeout,
        ),
        onKill: () => _teardown(
          mode: _TeardownMode.kill,
          isolate: isolate!,
          events: events,
          errors: errors,
          outbound: outbound,
          subscription: subscription,
          errorSubscription: errorSubscription,
          exited: exited,
          shutdownTimeout: shutdownTimeout,
        ),
      );
    } on Object {
      isolate?.kill(priority: Isolate.immediate);
      await subscription.cancel();
      await errorSubscription.cancel();
      events.close();
      errors.close();
      unawaited(outbound.close());
      rethrow;
    }
  }
}

/// In-process launcher used by tests and explicit direct modes.
///
/// The worker [WorkerMain] runs on the calling isolate, so no isolate is
/// spawned and [WorkerHandle.exited] completes on [WorkerHandle.close].
final class DirectWorkerLauncher implements WorkerLauncher {
  const DirectWorkerLauncher();

  @override
  Future<WorkerHandle> spawn<TStart>({
    required String debugName,
    required WorkerMain<TStart> main,
    required TStart start,
  }) async {
    final events = ReceivePort();
    final outbound = StreamController<Object?>();
    final commandPort = Completer<SendPort>();
    final exited = Completer<void>();

    final subscription = events.listen((Object? message) {
      final port = _readyCommandPort(message);
      if (port != null && !commandPort.isCompleted) {
        commandPort.complete(port);
        return;
      }
      if (!outbound.isClosed) outbound.add(message);
    });

    Future<void> teardown() async {
      if (!exited.isCompleted) exited.complete();
      await subscription.cancel();
      events.close();
      unawaited(outbound.close());
    }

    try {
      main(WorkerBootstrap<TStart>(start: start, hostPort: events.sendPort));
      final commands = await commandPort.future;
      return _IsolateWorkerHandle(
        identity: Object(),
        commands: commands,
        events: outbound.stream,
        exited: exited.future,
        onClose: teardown,
        onRelease: teardown,
        onKill: teardown,
      );
    } on Object {
      await subscription.cancel();
      events.close();
      unawaited(outbound.close());
      rethrow;
    }
  }
}

/// Worker-side helper. Call [start] once at the top of the entry point.
final class WorkerHost {
  WorkerHost._(this.control, this.send);

  /// Sends the ready handshake and returns the host-facing helper.
  static WorkerHost start(SendPort hostPort) {
    final control = ReceivePort();
    hostPort.send(<String, Object?>{
      'type': 'ready',
      'commandPort': control.sendPort,
    });
    return WorkerHost._(control, hostPort.send);
  }

  /// Host → worker commands.
  final ReceivePort control;

  /// Worker → host events.
  final void Function(Object? message) send;

  /// Closes the command port. Call from the worker's shutdown path so the
  /// isolate can exit once it has no more open ports or pending events.
  void dispose() => control.close();
}

final class _IsolateWorkerHandle implements WorkerHandle {
  _IsolateWorkerHandle({
    required this.identity,
    required this.commands,
    required this.events,
    required this.exited,
    required Future<void> Function() onClose,
    required Future<void> Function() onRelease,
    required Future<void> Function() onKill,
  }) : _onClose = onClose,
       _onRelease = onRelease,
       _onKill = onKill;

  @override
  final Object identity;

  @override
  final SendPort commands;

  @override
  final Stream<Object?> events;

  @override
  final Future<void> exited;

  final Future<void> Function() _onClose;
  final Future<void> Function() _onRelease;
  final Future<void> Function() _onKill;
  Future<void>? _teardownFuture;

  @override
  Future<void> close() => _teardownFuture ??= _onClose();

  @override
  Future<void> release() => _teardownFuture ??= _onRelease();

  @override
  Future<void> kill() => _teardownFuture ??= _onKill();
}

/// Sentinel sent through the event port by the exit listener.
///
/// A [String] (not a custom object) because exit-listener responses go through
/// a raw [SendPort].
const String _workerExitedSignal = '__teampilot_isolate_worker_exited__';

SendPort? _readyCommandPort(Object? message) {
  if (message is! Map || message['type'] != 'ready') return null;
  final commandPort = message['commandPort'];
  return commandPort is SendPort ? commandPort : null;
}

/// Waits for the ready handshake, failing fast if the worker exits or throws.
///
/// Uses a guarded completer rather than `Future.any`: the losing future would
/// otherwise throw into a listener nobody awaits once the other side wins.
Future<SendPort> _awaitReady({
  required Future<SendPort> ready,
  required Future<Object> failure,
  required Duration startupTimeout,
}) {
  final completer = Completer<SendPort>();
  var settled = false;

  ready.then((port) {
    if (settled) return;
    settled = true;
    completer.complete(port);
  });

  failure.then((error) {
    if (settled) return;
    settled = true;
    completer.completeError(error);
  });

  return completer.future.timeout(
    startupTimeout,
    onTimeout: () {
      settled = true;
      throw WorkerStartupException(
        'worker did not complete the ready handshake within $startupTimeout',
      );
    },
  );
}

(Object, StackTrace?) _splitWorkerError(Object? message) {
  if (message is List && message.length >= 2) {
    final stackTrace = message[1];
    return (
      message[0] ?? 'unknown worker error',
      stackTrace is StackTrace ? stackTrace : null,
    );
  }
  return (message ?? 'unknown worker error', null);
}

enum _TeardownMode { graceful, detach, kill }

Future<void> _teardown({
  required _TeardownMode mode,
  required Isolate isolate,
  required ReceivePort events,
  required ReceivePort errors,
  required StreamController<Object?> outbound,
  required StreamSubscription<dynamic> subscription,
  required StreamSubscription<dynamic> errorSubscription,
  required Completer<void> exited,
  required Duration shutdownTimeout,
}) async {
  switch (mode) {
    case _TeardownMode.graceful:
      try {
        await exited.future.timeout(shutdownTimeout);
      } on TimeoutException {
        isolate.kill(priority: Isolate.immediate);
        // The exit-listener response races with teardown; a kill is an exit.
        if (!exited.isCompleted) exited.complete();
      }
    case _TeardownMode.detach:
      break;
    case _TeardownMode.kill:
      isolate.kill(priority: Isolate.immediate);
      if (!exited.isCompleted) exited.complete();
  }
  await subscription.cancel();
  await errorSubscription.cancel();
  events.close();
  errors.close();
  if (!outbound.isClosed) unawaited(outbound.close());
}
