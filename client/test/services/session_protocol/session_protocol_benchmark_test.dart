@Tags(['integration'])
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/session_protocol/session_authority.dart';
import 'package:teampilot/services/session_protocol/session_channel.dart';
import 'package:teampilot/services/session_protocol/session_client.dart';
import 'package:teampilot/services/session_protocol/session_control_port.dart';
import 'package:teampilot/services/session_protocol/session_models.dart';
import 'package:teampilot/services/session_protocol/session_server.dart';

/// In-process session-plane probe: authority -> server -> client over an
/// unbuffered byte pipe. Reports throughput and idle apply latency; assertions
/// are deliberately loose (correctness + catastrophic-regression floors) so
/// slow CI cannot turn machine noise into a failure.
///
/// ```bash
/// cd client
/// dart run tool/run_tests.dart --tags=integration \
///   test/services/session_protocol/session_protocol_benchmark_test.dart
/// ```
void main() {
  test('content delta throughput and idle latency', () async {
    const cases = [
      (bytes: 0, count: 20000),
      (bytes: 256, count: 20000),
      (bytes: 1024, count: 20000),
      (bytes: 4096, count: 10000),
      (bytes: 16384, count: 4000),
    ];
    for (final item in cases) {
      final payload = 'x' * item.bytes;
      var received = 0;
      var lastPayload = '';
      final drained = Completer<void>();
      final harness = await _startHarness(
        onContentDelta: (delta) {
          lastPayload = delta.payload;
          received++;
          if (received == item.count && !drained.isCompleted) {
            drained.complete();
          }
        },
      );

      final sw = Stopwatch()..start();
      for (var i = 0; i < item.count; i++) {
        harness.authority.publishContentDelta(
          sessionId: 's1',
          memberId: 'm1',
          kind: 'acp.messages',
          payload: payload,
        );
      }
      await drained.future.timeout(const Duration(seconds: 60));
      sw.stop();

      final seconds = sw.elapsedMicroseconds / 1e6;
      final messagesPerSecond = item.count / seconds;
      final wireBytes = harness.pipe.server.bytesOut;
      final mebibytesPerSecond = wireBytes / (1024 * 1024) / seconds;
      // ignore: avoid_print — benchmark output
      print(
        'content ${item.bytes.toString().padLeft(5)}B: '
        '${item.count} msgs in ${sw.elapsedMilliseconds} ms = '
        '${_compact(messagesPerSecond)} msg/s, '
        '${mebibytesPerSecond.toStringAsFixed(1)} MiB/s, '
        '${(wireBytes / item.count).toStringAsFixed(0)} B/msg wire',
      );

      expect(received, item.count);
      expect(lastPayload.length, item.bytes);
      expect(messagesPerSecond, greaterThan(100));
      await harness.close();

      final idle = await _idleLatencies(payload: payload, rounds: 100);
      // ignore: avoid_print — benchmark output
      print(
        '  idle apply latency p50=${_ms(_percentile(idle, 0.50))} '
        'p95=${_ms(_percentile(idle, 0.95))} '
        'max=${_ms(idle.reduce((a, b) => a > b ? a : b))}',
      );
      expect(_percentile(idle, 0.95), lessThan(5000000));
    }
  });

  test('state delta throughput and unchanged-seat dedupe', () async {
    var deltas = 0;
    final first = Completer<void>();
    final harness = await _startHarness(
      onDelta: (_) {
        deltas++;
        if (!first.isCompleted) first.complete();
      },
    );

    SessionSeatActivity seat({required String state}) => SessionSeatActivity(
      sessionId: 's1',
      memberId: 'm1',
      state: state,
      readyToChat: true,
      disposition: 'active',
      updatedAt: 1735689600000,
    );

    harness.authority.updateSeats('s1', [seat(state: 'working')]);
    await first.future.timeout(const Duration(seconds: 5));

    harness.authority.updateSeats('s1', [seat(state: 'working')]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(deltas, 1, reason: 'unchanged seats must not reach the wire');

    const changes = 5000;
    final sw = Stopwatch()..start();
    for (var i = 0; i < changes; i++) {
      harness.authority.updateSeats('s1', [seat(state: i.isEven ? 'idle' : 'working')]);
    }
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (deltas < changes + 1 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    sw.stop();

    final seconds = sw.elapsedMicroseconds / 1e6;
    // ignore: avoid_print — benchmark output
    print(
      'state: $changes deltas in ${sw.elapsedMilliseconds} ms = '
      '${_compact(changes / seconds)} msg/s, '
      '${(harness.pipe.server.bytesOut / changes).toStringAsFixed(0)} B/msg wire',
    );
    expect(deltas, changes + 1);
    await harness.close();
  });

  test('turn.cancel intent round trip', () async {
    final harness = await _startHarness();
    // A busy seat makes turn.cancel reach the control port instead of noop.
    harness.authority.updateSeats('s1', [
      const SessionSeatActivity(
        sessionId: 's1',
        memberId: 'm1',
        state: 'working',
        readyToChat: true,
        disposition: 'active',
        updatedAt: 1735689600000,
      ),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    final latencies = <int>[];
    for (var i = 0; i < 200; i++) {
      final sw = Stopwatch()..start();
      final result = await harness.client.cancelTurn(sessionId: 's1', memberId: 'm1');
      sw.stop();
      expect(result.status, SessionIntentStatus.applied);
      latencies.add(sw.elapsedMicroseconds);
    }

    // ignore: avoid_print — benchmark output
    print(
      'intent turn.cancel: 200 round trips '
      'p50=${_ms(_percentile(latencies, 0.50))} '
      'p95=${_ms(_percentile(latencies, 0.95))} '
      'max=${_ms(latencies.reduce((a, b) => a > b ? a : b))}',
    );
    expect(_percentile(latencies, 0.95), lessThan(5000000));
    await harness.close();
  });
}

Future<List<int>> _idleLatencies({required String payload, required int rounds}) async {
  Completer<void>? waiter;
  final harness = await _startHarness(
    onContentDelta: (_) {
      waiter?.complete();
      waiter = null;
    },
  );
  final latencies = <int>[];
  for (var i = 0; i < rounds; i++) {
    final round = Completer<void>();
    waiter = round;
    final sw = Stopwatch()..start();
    harness.authority.publishContentDelta(
      sessionId: 's1',
      memberId: 'm1',
      kind: 'acp.messages',
      payload: payload,
    );
    await round.future.timeout(const Duration(seconds: 5));
    sw.stop();
    latencies.add(sw.elapsedMicroseconds);
  }
  await harness.close();
  return latencies;
}

Future<_Harness> _startHarness({
  void Function(SessionContentDelta delta)? onContentDelta,
  void Function(SessionDelta delta)? onDelta,
}) async {
  final authority = SessionAuthority(authorityId: 'bench-authority', controlPort: _Control());
  final pipe = _Pipe();
  final server = SessionServer(
    channel: pipe.server,
    authority: authority,
    deviceId: 'bench-authority',
  );
  final ready = Completer<void>();
  final client = SessionClient(
    channel: pipe.client,
    deviceId: 'bench-client',
    callbacks: SessionClientCallbacks(
      onReady: () {
        if (!ready.isCompleted) ready.complete();
      },
      onContentDelta: onContentDelta,
      onDelta: onDelta,
    ),
  );
  await server.start();
  await client.start();
  await ready.future.timeout(const Duration(seconds: 5));
  return _Harness(authority: authority, server: server, client: client, pipe: pipe);
}

int _percentile(List<int> values, double p) {
  final sorted = List<int>.of(values)..sort();
  return sorted[((sorted.length - 1) * p).round()];
}

String _ms(int microseconds) => '${(microseconds / 1000).toStringAsFixed(2)}ms';

String _compact(double value) {
  if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}k';
  return value.toStringAsFixed(0);
}

final class _Harness {
  _Harness({
    required this.authority,
    required this.server,
    required this.client,
    required this.pipe,
  });

  final SessionAuthority authority;
  final SessionServer server;
  final SessionClient client;
  final _Pipe pipe;

  Future<void> close() async {
    await client.close();
    await server.stop();
    await authority.dispose();
  }
}

final class _Control implements SessionControlPort {
  int cancels = 0;
  final List<String> edits = [];
  final List<String> editCancels = [];

  @override
  Future<void> cancelTurn({required String sessionId, required String memberId}) async {
    cancels++;
  }

  @override
  Future<void> editTurn({
    required String sessionId,
    required String memberId,
    required String operationId,
    required String userMessageId,
    required String text,
  }) async {
    edits.add(operationId);
  }

  @override
  Future<void> cancelEdit({
    required String sessionId,
    required String memberId,
    required String operationId,
  }) async {
    editCancels.add(operationId);
  }

  @override
  Future<void> refreshWorkspaceSessions(String workspaceId) async {}

  @override
  Future<void> adoptSession({
    required String workspaceId,
    required Map<String, Object?> entry,
  }) async {}

  @override
  Future<void> removeSession({required String workspaceId, required String sessionId}) async {}
}

final class _Pipe {
  _Pipe() {
    server = _Channel(this);
    client = _Channel(this);
  }

  late final _Channel server;
  late final _Channel client;

  void forward(_Channel from, List<int> data) {
    final target = identical(from, server) ? client : server;
    target.push(data);
  }
}

final class _Channel implements SessionByteChannel {
  _Channel(this._pipe);

  final _Pipe _pipe;
  final StreamController<List<int>> _incoming = StreamController<List<int>>.broadcast();
  int bytesOut = 0;
  bool closed = false;

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  void add(List<int> data) {
    if (closed) return;
    bytesOut += data.length;
    _pipe.forward(this, data);
  }

  void push(List<int> data) {
    if (closed || _incoming.isClosed) return;
    _incoming.add(data);
  }

  @override
  Future<void> close() async {
    if (closed) return;
    closed = true;
    if (!_incoming.isClosed) await _incoming.close();
  }
}
