import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

typedef HistoryWorkerFactoryResolver =
    HistoryWorkerFactory Function(HistoryContext context);

final class HistoryWorkerPool {
  HistoryWorkerPool({
    required HistoryWorkerFactoryResolver factoryResolver,
    this.timeout = const Duration(seconds: 30),
  }) : _factoryResolver = factoryResolver {
    if (timeout != null && timeout! <= Duration.zero) {
      throw ArgumentError.value(timeout, 'timeout');
    }
  }

  final HistoryWorkerFactoryResolver _factoryResolver;
  final Duration? timeout;
  final Map<HistoryWorkerSpec, HistoryWorker> _workers = {};
  final Map<HistoryWorkerSpec, Future<void>> _tails = {};
  bool _closed = false;
  Future<void>? _closeFuture;

  Future<HistoryWorkerResult> run(
    HistoryWorkerSpec spec, {
    required List<int> bytes,
    Duration? timeout,
  }) {
    if (_closed) {
      return Future<HistoryWorkerResult>.error(
        StateError('History worker pool is closed'),
      );
    }
    return _serialized(
      spec,
      () => _run(spec, bytes: bytes, timeout: timeout ?? this.timeout),
    );
  }

  Future<HistoryWorkerResult> _run(
    HistoryWorkerSpec spec, {
    required List<int> bytes,
    required Duration? timeout,
  }) async {
    final worker = _workers.putIfAbsent(
      spec,
      () => _factoryResolver(spec.context).create(spec),
    );
    try {
      final request = HistoryWorkerRequest(spec: spec, bytes: bytes);
      final result = worker.run(request);
      return timeout == null ? await result : await result.timeout(timeout);
    } on Object {
      _discard(spec, worker);
      rethrow;
    }
  }

  void _discard(HistoryWorkerSpec spec, HistoryWorker worker) {
    if (identical(_workers[spec], worker)) _workers.remove(spec);
    try {
      worker.cancel();
    } on Object {
      // Preserve the run failure; disposal still retries remaining workers.
    }
    unawaited(
      worker.close().onError<Object>((Object error, StackTrace stackTrace) {}),
    );
  }

  Future<T> _serialized<T>(
    HistoryWorkerSpec spec,
    Future<T> Function() action,
  ) {
    final previous = _tails[spec] ?? Future<void>.value();
    final result = previous.then((_) => action());
    final tail = result.then<void>((_) {}, onError: (_) {});
    _tails[spec] = tail;
    unawaited(
      tail.then((_) {
        if (identical(_tails[spec], tail)) _tails.remove(spec);
      }),
    );
    return result;
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    _closed = true;
    await Future.wait(_tails.values.toList(growable: false));
    final workers = _workers.values.toList(growable: false);
    _workers.clear();
    Object? failure;
    StackTrace? failureStackTrace;
    for (final worker in workers) {
      try {
        await worker.close();
      } on Object catch (error, stackTrace) {
        failure ??= error;
        failureStackTrace ??= stackTrace;
      }
    }
    if (failure != null) {
      Error.throwWithStackTrace(failure, failureStackTrace!);
    }
  }
}
