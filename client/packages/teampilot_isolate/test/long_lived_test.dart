import 'dart:async';
import 'dart:isolate';

import 'package:teampilot_isolate/teampilot_isolate.dart';
import 'package:test/test.dart';

/// Echoes every command back as `{'echo': message}` and exits on `shutdown`.
@pragma('vm:entry-point')
void _echoWorker(WorkerBootstrap<String> bootstrap) {
  final host = WorkerHost.start(bootstrap.hostPort);
  host.control.listen((Object? message) {
    if (message == 'shutdown') {
      host.dispose();
      return;
    }
    host.send(<String, Object?>{'echo': message});
  });
}

/// Never sends the ready handshake. The timer keeps the isolate alive so the
/// startup-timeout path is exercised instead of "exited before ready".
@pragma('vm:entry-point')
void _silentWorker(WorkerBootstrap<String> bootstrap) {
  Timer(const Duration(seconds: 30), () {});
}

/// Throws before completing the ready handshake.
@pragma('vm:entry-point')
void _failingWorker(WorkerBootstrap<String> bootstrap) {
  throw StateError('boom');
}

/// Completes the handshake but ignores every command and never exits.
@pragma('vm:entry-point')
void _hungWorker(WorkerBootstrap<String> bootstrap) {
  final host = WorkerHost.start(bootstrap.hostPort);
  host.control.listen((Object? _) {});
  Timer(const Duration(minutes: 1), () {});
}

void main() {
  const launcher = IsolateWorkerLauncher(
    startupTimeout: Duration(milliseconds: 300),
    shutdownTimeout: Duration(milliseconds: 300),
  );

  test(
    'spawns, completes the ready handshake, and round-trips messages',
    () async {
      final handle = await launcher.spawn<String>(
        debugName: 'echo',
        main: _echoWorker,
        start: 'hello',
      );
      addTearDown(handle.close);

      final events = <Object?>[];
      final subscription = handle.events.listen(events.add);
      addTearDown(subscription.cancel);

      handle.commands.send('ping');
      await _until(() => events.isNotEmpty);

      expect(events, [
        {'echo': 'ping'},
      ]);
      expect(handle.identity, isA<Isolate>());
    },
  );

  test(
    'surfaces a startup timeout when the worker never sends ready',
    () async {
      await expectLater(
        launcher.spawn<String>(
          debugName: 'silent',
          main: _silentWorker,
          start: '',
        ),
        throwsA(isA<WorkerStartupException>()),
      );
    },
  );

  test('surfaces an early exit when the worker throws before ready', () async {
    await expectLater(
      launcher.spawn<String>(
        debugName: 'failing',
        main: _failingWorker,
        start: '',
      ),
      throwsA(isA<WorkerStartupException>()),
    );
  });

  test('close waits for a graceful worker exit', () async {
    final handle = await launcher.spawn<String>(
      debugName: 'graceful',
      main: _echoWorker,
      start: '',
    );
    final done = expectLater(handle.events, emitsDone);

    handle.commands.send('shutdown');
    await handle.exited.timeout(const Duration(seconds: 2));
    await handle.close();
    await done;
  });

  test('close kills a worker that ignores shutdown', () async {
    final handle = await launcher.spawn<String>(
      debugName: 'hung',
      main: _hungWorker,
      start: '',
    );

    final stopwatch = Stopwatch()..start();
    await handle.close().timeout(const Duration(seconds: 2));
    stopwatch.stop();

    expect(
      stopwatch.elapsed,
      greaterThanOrEqualTo(const Duration(milliseconds: 250)),
    );
    await handle.exited.timeout(const Duration(seconds: 2));
  });

  test('release tears down host plumbing without waiting for exit', () async {
    final handle = await launcher.spawn<String>(
      debugName: 'release',
      main: _hungWorker,
      start: '',
    );

    final stopwatch = Stopwatch()..start();
    await handle.release();
    stopwatch.stop();

    expect(stopwatch.elapsed, lessThan(const Duration(milliseconds: 200)));
    (handle.identity as Isolate).kill(priority: Isolate.immediate);
  });

  test('kill tears down a hung worker without waiting', () async {
    final handle = await launcher.spawn<String>(
      debugName: 'kill',
      main: _hungWorker,
      start: '',
    );

    final stopwatch = Stopwatch()..start();
    await handle.kill();
    stopwatch.stop();

    expect(stopwatch.elapsed, lessThan(const Duration(milliseconds: 200)));
    await handle.exited.timeout(const Duration(seconds: 2));
  });

  test('direct launcher runs the worker in-process', () async {
    const direct = DirectWorkerLauncher();
    final handle = await direct.spawn<String>(
      debugName: 'direct-echo',
      main: _echoWorker,
      start: '',
    );
    addTearDown(handle.close);

    final events = <Object?>[];
    final subscription = handle.events.listen(events.add);
    addTearDown(subscription.cancel);

    handle.commands.send('ping');
    await _until(() => events.isNotEmpty);

    expect(events, [
      {'echo': 'ping'},
    ]);
    expect(handle.identity, isNot(isA<Isolate>()));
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
