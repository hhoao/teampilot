import 'dart:async';

import 'package:teampilot_isolate/teampilot_isolate.dart';
import 'package:test/test.dart';

final class _NoStart {
  const _NoStart();
}

/// Echoes payloads; `boom` throws, `hang` never answers.
@pragma('vm:entry-point')
void _echoWorker(WorkerBootstrap<_NoStart> bootstrap) {
  final host = WorkerHost.start(bootstrap.hostPort);
  WorkerRpcHost.start(
    host,
    handle: (Object? payload) {
      if (payload == 'boom') throw StateError('boom');
      if (payload == 'hang') return Completer<Object?>().future;
      return 'echo:$payload';
    },
  );
}

/// Answers immediately but exits when the host sends the raw `exit` command.
@pragma('vm:entry-point')
void _exitWorker(WorkerBootstrap<_NoStart> bootstrap) {
  final host = WorkerHost.start(bootstrap.hostPort);
  WorkerRpcHost.start(
    host,
    handle: (Object? payload) =>
        payload == 'hang' ? Completer<Object?>().future : payload,
    onControl: (Object? message) {
      if (message == 'exit') host.dispose();
    },
  );
}

/// Counts dispatched requests and gates the first one so serial dispatch is
/// observable from the test.
@pragma('vm:entry-point')
void _serialWorker(WorkerBootstrap<_NoStart> bootstrap) {
  final host = WorkerHost.start(bootstrap.hostPort);
  var next = 0;
  final gate = Completer<void>();
  WorkerRpcHost.start(
    host,
    handle: (Object? payload) async {
      final mine = ++next;
      if (mine == 1) await gate.future;
      return mine;
    },
    onControl: (Object? message) {
      if (message == 'open') gate.complete();
    },
  );
}

void main() {
  const direct = DirectWorkerLauncher();

  test('round-trips a request through a worker', () async {
    final handle = await direct.spawn<_NoStart>(
      debugName: 'rpc-echo',
      main: _echoWorker,
      start: const _NoStart(),
    );
    final client = WorkerRpcClient(handle);
    addTearDown(() async {
      client.dispose();
      await handle.close();
    });

    expect(await client.call<String>('hi'), 'echo:hi');
    expect(client.pendingCount, 0);
  });

  test('propagates a handler error to the caller', () async {
    final handle = await direct.spawn<_NoStart>(
      debugName: 'rpc-error',
      main: _echoWorker,
      start: const _NoStart(),
    );
    final client = WorkerRpcClient(handle);
    addTearDown(() async {
      client.dispose();
      await handle.close();
    });

    await expectLater(
      client.call<void>('boom'),
      throwsA(isA<StateError>().having((e) => e.message, 'message', 'boom')),
    );
  });

  test('request timeout notifies onFailure and throws', () async {
    final handle = await direct.spawn<_NoStart>(
      debugName: 'rpc-timeout',
      main: _echoWorker,
      start: const _NoStart(),
    );
    final failures = <Object>[];
    final client = WorkerRpcClient(
      handle,
      requestTimeout: const Duration(milliseconds: 50),
      onFailure: (error, _) => failures.add(error),
    );
    addTearDown(() async {
      client.dispose();
      await handle.kill();
    });

    await expectLater(
      client.call<void>('hang'),
      throwsA(isA<TimeoutException>()),
    );
    expect(failures.single, isA<TimeoutException>());
    expect(client.isDead, isTrue);
  });

  test('dispose fails a pending call', () async {
    final handle = await direct.spawn<_NoStart>(
      debugName: 'rpc-dispose',
      main: _echoWorker,
      start: const _NoStart(),
    );
    final client = WorkerRpcClient(
      handle,
      requestTimeout: const Duration(seconds: 10),
    );
    addTearDown(() async {
      client.dispose();
      await handle.kill();
    });

    final pending = client.call<void>('hang');
    final expectation = expectLater(pending, throwsA(isA<StateError>()));
    await _until(() => client.pendingCount == 1);
    client.dispose();

    await expectation;
  });

  test('serial client dispatches one call at a time', () async {
    final handle = await direct.spawn<_NoStart>(
      debugName: 'rpc-serial',
      main: _serialWorker,
      start: const _NoStart(),
    );
    final client = WorkerRpcClient(handle);
    addTearDown(() async {
      client.dispose();
      await handle.close();
    });

    final first = client.call<int>('a');
    await _until(() => client.pendingCount == 1);
    final second = client.call<int>('b');
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // The second call is queued behind the gated first one, not dispatched.
    expect(client.pendingCount, 1);
    handle.commands.send('open');

    expect(await first, 1);
    expect(await second, 2);
  });

  test('worker exit fails a pending call and notifies onFailure', () async {
    final handle = await const IsolateWorkerLauncher().spawn<_NoStart>(
      debugName: 'rpc-exit',
      main: _exitWorker,
      start: const _NoStart(),
    );
    final failures = <Object>[];
    final client = WorkerRpcClient(
      handle,
      requestTimeout: const Duration(seconds: 10),
      onFailure: (error, _) => failures.add(error),
    );
    addTearDown(() async {
      client.dispose();
      await handle.kill();
    });

    final pending = client.call<void>('hang');
    final expectation = expectLater(pending, throwsA(isA<StateError>()));
    await _until(() => client.pendingCount == 1);
    handle.commands.send('exit');

    await expectation;
    expect(failures.single, isA<StateError>());
  });
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('condition not met before deadline');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
