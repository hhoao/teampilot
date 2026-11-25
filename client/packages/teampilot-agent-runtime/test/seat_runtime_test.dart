import 'dart:async';

import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('start publishes ready only after channel ready signal', () async {
    final harness = _Harness();
    final seat = harness.runtime();

    final start = seat.start();
    await Future<void>.delayed(Duration.zero);
    expect(seat.snapshot.lifecycle, SeatLifecycleState.starting);
    harness.channel.emit(const SeatReadySignal());
    await start;
    await Future<void>.delayed(Duration.zero);

    expect(seat.snapshot.lifecycle, SeatLifecycleState.ready);
    expect(seat.snapshot.connection, ConnectionState.up);
  });

  test(
    'prompt moves through queued submitted acknowledged running completed',
    () async {
      final harness = _Harness();
      final seat = harness.runtime();
      await harness.start(seat);

      final receiptFuture = seat.submitPrompt(_prompt('d1', 'hello'));
      expect(seat.snapshot.activeDelivery?.state, PromptDeliveryState.queued);
      await Future<void>.delayed(Duration.zero);
      expect(
        seat.snapshot.activeDelivery?.state,
        PromptDeliveryState.submitted,
      );

      harness.channel.emit(const PromptAcknowledgedSignal(deliveryId: 'd1'));
      harness.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));
      expect(seat.snapshot.activeDelivery?.state, PromptDeliveryState.running);
      harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));

      final receipt = await receiptFuture;
      expect(receipt.state, PromptDeliveryState.completed);
    },
  );

  test('same idempotency key returns existing receipt', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);

    final first = seat.submitPrompt(_prompt('d1', 'hello'));
    await Future<void>.delayed(Duration.zero);
    harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));
    await first;

    final second = await seat.submitPrompt(_prompt('d1', 'hello'));
    expect(second.deliveryId, 'd1');
    expect(harness.channel.submissions, hasLength(1));
  });

  test('late signal from old generation is ignored after reconnect', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);
    final oldController = harness.channel.controller;

    final reconnect = seat.reconnect();
    await Future<void>.delayed(Duration.zero);
    oldController.add(const TurnStartedSignal(deliveryId: 'stale'));
    await Future<void>.delayed(Duration.zero);
    harness.channel.emit(const SeatReadySignal());
    await reconnect;

    expect(seat.snapshot.generation, 2);
    expect(seat.snapshot.turn, TurnState.idle);
  });

  test('ended runtime cannot be restarted', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);
    await seat.close();

    expect(seat.snapshot.lifecycle, SeatLifecycleState.ended);
    await expectLater(seat.start(), throwsStateError);
    await expectLater(seat.submitPrompt(_prompt('d1', 'x')), throwsStateError);
  });

  test(
    'auth required uses recovery handler and reconnects on success',
    () async {
      final harness = _Harness();
      final seat = harness.runtime();
      await harness.start(seat);

      harness.channel.emit(const AuthRequiredSignal(message: 'login'));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await Future<void>.delayed(Duration.zero);
      harness.channel.emit(const SeatReadySignal());
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(harness.recovery.calls, hasLength(1));
      expect(seat.snapshot.lifecycle, SeatLifecycleState.ready);
      expect(seat.snapshot.generation, 2);
    },
  );

  test(
    'second prompt resets a completed turn before starting a new one',
    () async {
      final harness = _Harness();
      final seat = harness.runtime();
      await harness.start(seat);

      final first = seat.submitPrompt(_prompt('d1', 'hello'));
      await Future<void>.delayed(Duration.zero);
      harness.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));
      harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));
      await first;
      expect(seat.snapshot.turn, TurnState.completed);

      final second = seat.submitPrompt(_prompt('d2', 'world'));
      expect(seat.snapshot.turn, TurnState.idle);
      await Future<void>.delayed(Duration.zero);
      harness.channel.emit(const TurnStartedSignal(deliveryId: 'd2'));
      expect(seat.snapshot.turn, TurnState.running);
      harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd2'));

      final receipt = await second;
      expect(receipt.deliveryId, 'd2');
      expect(receipt.state, PromptDeliveryState.completed);
    },
  );

  test('stale delayed connect result is closed and never activated', () async {
    final connector = _DelayedConnector();
    final seat = SeatRuntime(
      binding: _binding,
      seat: const SeatRef(sessionId: 's', memberId: 'm'),
      connector: connector,
      recovery: _FakeRecovery(),
      logger: _FakeLogger(),
      idGenerator: _IdGenerator().call,
    );

    final first = seat.start();
    await Future<void>.delayed(Duration.zero);
    final firstChannel = connector.complete(1);
    await Future<void>.delayed(Duration.zero);
    firstChannel.emit(const SeatReadySignal());
    await first;
    expect(seat.snapshot.generation, 1);

    final staleReconnect = seat.reconnect();
    final latestReconnect = seat.reconnect();
    await Future<void>.delayed(Duration.zero);

    final staleChannel = connector.complete(2);
    await Future<void>.delayed(Duration.zero);
    expect(
      staleChannel.closed,
      isTrue,
      reason: 'a connect result from an old generation must be closed',
    );

    final activeChannel = connector.complete(3);
    await staleReconnect;
    await latestReconnect;

    staleChannel.emit(const TurnStartedSignal(deliveryId: 'stale'));
    expect(seat.snapshot.turn, TurnState.idle);

    activeChannel.emit(const SeatReadySignal());
    expect(seat.snapshot.connection, ConnectionState.up);
    expect(seat.snapshot.generation, 3);
  });

  test('reconnect retries after a failed connection', () async {
    final harness = _Harness();
    harness.connector.failures.add(2);
    final seat = harness.runtime();
    await harness.start(seat);
    expect(seat.snapshot.connection, ConnectionState.up);

    await seat.reconnect();
    expect(seat.snapshot.connection, ConnectionState.failed);
    expect(seat.snapshot.lifecycle, SeatLifecycleState.ready);

    await seat.reconnect();
    harness.channel.emit(const SeatReadySignal());
    expect(seat.snapshot.connection, ConnectionState.up);
    expect(seat.snapshot.generation, 3);
  });

  test('cancel moves turn to cancelling then cancelled', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);
    final receipt = seat.submitPrompt(_prompt('d1', 'hello'));
    await Future<void>.delayed(Duration.zero);
    harness.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));

    final current = seat.snapshot.activeDelivery!;
    final cancel = seat.cancel(current);
    expect(seat.snapshot.turn, TurnState.cancelling);
    harness.channel.emit(const TurnCancelledSignal(deliveryId: 'd1'));
    await cancel;
    await receipt;

    expect(seat.snapshot.turn, TurnState.cancelled);
  });

  test('auth needs user action ends the seat', () async {
    final harness = _Harness();
    harness.recovery.outcome = SeatRecoveryOutcome.needsUserAction;
    final seat = harness.runtime();
    await harness.start(seat);

    harness.channel.emit(const AuthRequiredSignal(message: 'login'));
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(seat.snapshot.lifecycle, SeatLifecycleState.ended);
  });

  test('auth recovery failure marks the seat failed', () async {
    final harness = _Harness();
    harness.recovery.outcome = SeatRecoveryOutcome.failed;
    final seat = harness.runtime();
    await harness.start(seat);

    harness.channel.emit(const AuthRequiredSignal(message: 'login'));
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(seat.snapshot.lifecycle, SeatLifecycleState.failed);
  });

  test('dispose closes channel and releases snapshot stream', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);

    await seat.dispose();

    expect(seat.snapshot.lifecycle, SeatLifecycleState.disposed);
    expect(harness.channel.closeCalls, 1);
    await expectLater(seat.snapshots, emitsDone);
  });
}

PromptRequest _prompt(String id, String text) => PromptRequest(
  seat: const SeatRef(sessionId: 's', memberId: 'm'),
  text: text,
  idempotencyKey: id,
);

final class _Harness {
  _Harness() {
    recovery = _FakeRecovery();
    connector = _FakeConnector();
  }

  late final _FakeRecovery recovery;
  late final _FakeConnector connector;

  /// The most recently connected channel; each connection gets a fresh one.
  _FakeChannel get channel => connector.current;

  SeatRuntime runtime() => SeatRuntime(
    binding: _binding,
    seat: const SeatRef(sessionId: 's', memberId: 'm'),
    connector: connector,
    recovery: recovery,
    logger: _FakeLogger(),
    idGenerator: _IdGenerator().call,
  );

  Future<void> start(SeatRuntime seat) async {
    final start = seat.start();
    await Future<void>.delayed(Duration.zero);
    channel.emit(const SeatReadySignal());
    await start;
  }
}

final _binding = SeatBinding(
  agentId: const AgentId('fake'),
  environment: const EnvironmentRevision(planeId: 'home', revision: 1),
  workTarget: const WorkTargetRef(id: 'local'),
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: 'digest',
  securityPolicy: LaunchSecurityPolicy.fullAccess,
);

final class _FakeConnector implements SeatConnector {
  final channels = <_FakeChannel>[];
  final Set<int> failures = {};
  int _count = 0;

  _FakeChannel get current => channels.last;

  @override
  Future<SeatChannel> connect(SeatBinding binding) async {
    final attempt = ++_count;
    if (failures.contains(attempt)) {
      throw StateError('connect failed on attempt $attempt');
    }
    final channel = _FakeChannel();
    channels.add(channel);
    return channel;
  }
}

/// Connector whose connect() futures are completed manually, so a stale
/// connection result can land after a newer generation has already started.
final class _DelayedConnector implements SeatConnector {
  final connections = <Completer<SeatChannel>>[];

  @override
  Future<SeatChannel> connect(SeatBinding binding) {
    final completer = Completer<SeatChannel>();
    connections.add(completer);
    return completer.future;
  }

  _FakeChannel complete(int attempt) {
    final channel = _FakeChannel();
    connections[attempt - 1].complete(channel);
    return channel;
  }
}

final class _FakeChannel implements SeatChannel {
  final controller = StreamController<SeatSignal>.broadcast(sync: true);
  final submissions = <SeatSubmission>[];
  bool closed = false;
  int closeCalls = 0;

  @override
  Stream<SeatSignal> get signals => controller.stream;

  void emit(SeatSignal signal) => controller.add(signal);

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async {
    submissions.add(submission);
    return const SeatSubmissionResult(status: SeatSubmissionStatus.submitted);
  }

  @override
  Future<void> cancel(SeatCancelRequest request) async {}

  @override
  Future<void> respond(SeatInteractionResponse response) async {}

  @override
  Future<void> close() async {
    closeCalls++;
    closed = true;
  }
}

final class _FakeRecovery implements SeatRecoveryHandler {
  final calls = <String>[];
  SeatRecoveryOutcome outcome = SeatRecoveryOutcome.recovered;

  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async {
    calls.add(reason);
    return outcome;
  }
}

final class _FakeLogger implements AgentRuntimeLogger {
  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}

final class _IdGenerator {
  int _value = 0;

  String call() => 'generated-${++_value}';
}
