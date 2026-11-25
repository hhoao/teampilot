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
}

PromptRequest _prompt(String id, String text) => PromptRequest(
  seat: const SeatRef(sessionId: 's', memberId: 'm'),
  text: text,
  idempotencyKey: id,
);

final class _Harness {
  _Harness() {
    channel = _FakeChannel();
    recovery = _FakeRecovery();
    connector = _FakeConnector(channel);
  }

  late final _FakeChannel channel;
  late final _FakeRecovery recovery;
  late final _FakeConnector connector;

  SeatRuntime runtime() => SeatRuntime(
    binding: _binding,
    seat: const SeatRef(sessionId: 's', memberId: 'm'),
    connector: connector,
    recovery: recovery,
    logger: _FakeLogger(),
    idGenerator: _IdGenerator(),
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
  _FakeConnector(this.channel);

  final _FakeChannel channel;

  @override
  Future<SeatChannel> connect(SeatBinding binding) async => channel;
}

final class _FakeChannel implements SeatChannel {
  final controller = StreamController<SeatSignal>.broadcast(sync: true);
  final submissions = <SeatSubmission>[];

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
  Future<void> close() async {}
}

final class _FakeRecovery implements SeatRecoveryHandler {
  final calls = <String>[];

  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async {
    calls.add(reason);
    return SeatRecoveryOutcome.recovered;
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
