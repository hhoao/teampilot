import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('same work is serialized and reuses one worker', () async {
    final factory = _Factory();
    final pool = HistoryWorkerPool(factoryResolver: (_) => factory);
    var active = 0;
    var maxActive = 0;
    var runs = 0;
    factory.onRun = (_) async {
      runs++;
      active++;
      maxActive = active > maxActive ? active : maxActive;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      active--;
      return _result();
    };

    final results = await Future.wait([
      pool.run(_spec, bytes: const [1]),
      pool.run(_spec, bytes: const [1]),
    ]);

    expect(results, hasLength(2));
    expect(runs, 2);
    expect(maxActive, 1);
    expect(factory.workers, hasLength(1));
    await pool.close();
    expect(factory.workers.single.closeCalls, 1);
  });

  test('different context roots do not share a lock', () async {
    final factory = _Factory();
    final pool = HistoryWorkerPool(factoryResolver: (_) => factory);
    final started = Completer<void>();
    final release = Completer<void>();
    factory.onRun = (spec) async {
      if (spec.context.rootIdentity == 'root-a') {
        started.complete();
        await release.future;
      }
      return _result();
    };

    final first = pool.run(_spec, bytes: const [1]);
    await started.future;
    final secondContext = _spec.context.copyWith(rootIdentity: 'root-b');
    final second = pool.run(
      _spec.copyWith(context: secondContext),
      bytes: const [2],
    );
    expect(await second, isA<HistorySnapshotResult>());
    release.complete();
    expect(await first, isA<HistorySnapshotResult>());
    expect(factory.workers, hasLength(2));
    await pool.close();
  });

  test('timeout closes and discards the worker before a retry', () async {
    final factory = _Factory();
    final pool = HistoryWorkerPool(
      factoryResolver: (_) => factory,
      timeout: const Duration(milliseconds: 5),
    );
    factory.onRun = (_) async {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      return _result();
    };

    await expectLater(
      pool.run(_spec, bytes: const [1]),
      throwsA(isA<TimeoutException>()),
    );
    expect(factory.workers.single.cancelCalls, 1);
    expect(factory.workers.single.closeCalls, 1);

    factory.onRun = (_) async => _result();
    expect(
      await pool.run(_spec, bytes: const [1]),
      isA<HistorySnapshotResult>(),
    );
    expect(factory.workers, hasLength(2));
    await pool.close();
    expect(factory.workers.last.closeCalls, 1);
  });

  test('timeout does not wait for a stuck worker close', () async {
    final factory = _Factory();
    final pool = HistoryWorkerPool(
      factoryResolver: (_) => factory,
      timeout: const Duration(milliseconds: 5),
    );
    final runGate = Completer<void>();
    final closeGate = Completer<void>();
    factory.onRun = (_) => runGate.future.then((_) => _result());
    factory.onClose = () => closeGate.future;

    await expectLater(
      pool.run(_spec, bytes: const [1]),
      throwsA(isA<TimeoutException>()),
    );
    expect(factory.workers.single.cancelCalls, 1);
    await pool.close().timeout(const Duration(seconds: 1));
    expect(factory.workers.single.closeCalls, 1);
    runGate.complete();
    closeGate.complete();
  });

  test('worker failure closes and discards only that worker', () async {
    final factory = _Factory();
    final pool = HistoryWorkerPool(factoryResolver: (_) => factory);
    factory.onRun = (_) async => throw StateError('decoder crashed');

    await expectLater(pool.run(_spec, bytes: const [1]), throwsStateError);
    expect(factory.workers.single.closeCalls, 1);

    factory.onRun = (_) async => _result();
    expect(
      await pool.run(_spec, bytes: const [1]),
      isA<HistorySnapshotResult>(),
    );
    expect(factory.workers, hasLength(2));
    await pool.close();
  });

  test('close drains accepted work and rejects new work', () async {
    final factory = _Factory();
    final pool = HistoryWorkerPool(factoryResolver: (_) => factory);
    final started = Completer<void>();
    final release = Completer<void>();
    factory.onRun = (_) async {
      started.complete();
      await release.future;
      return _result();
    };

    final pending = pool.run(_spec, bytes: const [1]);
    await started.future;
    final closing = pool.close();
    expect(pool.close(), same(closing));
    await expectLater(pool.run(_spec, bytes: const [2]), throwsStateError);
    release.complete();
    expect(await pending, isA<HistorySnapshotResult>());
    await closing;
    expect(factory.workers.single.closeCalls, 1);
  });
}

final _spec = HistoryWorkerSpec(
  context: const HistoryContext(
    sessionId: 'session',
    memberId: 'member',
    agentId: AgentId('fake'),
    rootIdentity: 'root-a',
  ),
  source: const TranscriptSource(
    id: 'source',
    kind: TranscriptSourceKind.jsonl,
    path: '/root/session.jsonl',
  ),
  mode: HistoryReadMode.full,
);

HistorySnapshotResult _result() => HistorySnapshotResult(
  HistorySnapshot(
    id: 'snapshot',
    context: _spec.context,
    source: _spec.source,
    revision: 'revision',
    entries: const [],
  ),
);

final class _Factory implements HistoryWorkerFactory {
  final workers = <_Worker>[];
  Future<HistoryWorkerResult> Function(HistoryWorkerSpec)? onRun;
  Future<void> Function()? onClose;

  @override
  HistoryWorker create(HistoryWorkerSpec spec) {
    final worker = _Worker(() => onRun!(spec), onClose: onClose);
    workers.add(worker);
    return worker;
  }
}

final class _Worker implements HistoryWorker {
  _Worker(this._run, {this.onClose});

  final Future<HistoryWorkerResult> Function() _run;
  final Future<void> Function()? onClose;
  int cancelCalls = 0;
  int closeCalls = 0;

  @override
  Future<HistoryWorkerResult> run(HistoryWorkerRequest request) => _run();

  @override
  void cancel() => cancelCalls++;

  @override
  Future<void> close() async {
    closeCalls++;
    await (onClose?.call() ?? Future<void>.value());
  }
}

extension on HistoryContext {
  HistoryContext copyWith({required String rootIdentity}) => HistoryContext(
    sessionId: sessionId,
    memberId: memberId,
    agentId: agentId,
    nativeSession: nativeSession,
    rootIdentity: rootIdentity,
  );
}

extension on HistoryWorkerSpec {
  HistoryWorkerSpec copyWith({required HistoryContext context}) =>
      HistoryWorkerSpec(
        context: context,
        source: source,
        mode: mode,
        cursor: cursor,
        previous: previous,
        limit: limit,
      );
}
