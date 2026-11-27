import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide RuntimeEventIngress;
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/runtime_event_test_support.dart';

void main() {
  test('start publishes ready only after channel ready signal', () async {
    final harness = _Harness();
    final seat = harness.runtime();

    final start = seat.start();
    await Future<void>.delayed(Duration.zero);
    expect(seat.snapshot.lifecycle, SeatLifecycleState.starting);
    harness.channel.emit(const SeatReadySignal(nativeSessionId: 'native-1'));
    await start;
    await Future<void>.delayed(Duration.zero);

    expect(seat.snapshot.lifecycle, SeatLifecycleState.ready);
    expect(seat.snapshot.connection, ConnectionState.up);
    expect(
      seat.snapshot.binding.nativeSession,
      const NativeSessionHandle('native-1'),
    );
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

  test('acknowledgement before submit result is not lost', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);
    harness.channel.onSubmit = (submission) {
      harness.channel.emit(
        PromptAcknowledgedSignal(deliveryId: submission.deliveryId),
      );
      harness.channel.emit(
        TurnStartedSignal(deliveryId: submission.deliveryId),
      );
    };

    final receiptFuture = seat.submitPrompt(_prompt('d1', 'hello'));
    await Future<void>.delayed(Duration.zero);
    expect(seat.snapshot.activeDelivery?.state, PromptDeliveryState.running);
    harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));

    expect((await receiptFuture).state, PromptDeliveryState.completed);
  });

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
      eventIngress: _eventIngress(),
      clock: _clock,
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

  test(
    'cancel reaches channel for a queued delivery without starting a turn',
    () async {
      final harness = _Harness();
      final seat = harness.runtime();
      await harness.start(seat);

      final receiptFuture = seat.submitPrompt(_prompt('d1', 'hello'));
      final current = seat.snapshot.activeDelivery!;
      expect(current.state, PromptDeliveryState.queued);

      await seat.cancel(current);

      expect(harness.channel.cancels.single.deliveryId, 'd1');
      expect(seat.snapshot.turn, TurnState.idle);
      harness.channel.emit(const TurnCancelledSignal(deliveryId: 'd1'));
      expect((await receiptFuture).state, PromptDeliveryState.completed);
      expect(seat.snapshot.turn, TurnState.idle);
    },
  );

  for (final deliveryState in [
    PromptDeliveryState.submitted,
    PromptDeliveryState.acknowledged,
  ]) {
    test(
      'cancel reaches channel for $deliveryState delivery while turn is idle',
      () async {
        final harness = _Harness();
        final seat = harness.runtime();
        await harness.start(seat);

        final receiptFuture = seat.submitPrompt(_prompt('d1', 'hello'));
        await Future<void>.delayed(Duration.zero);
        if (deliveryState == PromptDeliveryState.acknowledged) {
          harness.channel.emit(
            const PromptAcknowledgedSignal(deliveryId: 'd1'),
          );
        }
        final current = seat.snapshot.activeDelivery!;
        expect(current.state, deliveryState);
        expect(seat.snapshot.turn, TurnState.idle);

        final cancel = seat.cancel(current);

        expect(harness.channel.cancels.single.deliveryId, 'd1');
        expect(seat.snapshot.turn, TurnState.cancelling);
        harness.channel.emit(const TurnCancelledSignal(deliveryId: 'd1'));
        await cancel;

        final receipt = await receiptFuture;
        expect(receipt.state, PromptDeliveryState.completed);
        expect(seat.snapshot.turn, TurnState.cancelled);
      },
    );
  }

  test('agent-initiated cancellation from running ends the turn', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);
    final receipt = seat.submitPrompt(_prompt('d1', 'hello'));
    await Future<void>.delayed(Duration.zero);
    harness.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));
    expect(seat.snapshot.turn, TurnState.running);

    harness.channel.emit(const TurnCancelledSignal(deliveryId: 'd1'));

    expect(seat.snapshot.turn, TurnState.cancelled);
    expect(harness.channel.cancels, isEmpty);
    final result = await receipt;
    expect(result.state, PromptDeliveryState.completed);
  });

  test(
    'agent-initiated cancellation from waitingInput ends the turn',
    () async {
      final harness = _Harness();
      final seat = harness.runtime();
      await harness.start(seat);
      final receipt = seat.submitPrompt(_prompt('d1', 'hello'));
      await Future<void>.delayed(Duration.zero);
      harness.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));
      harness.channel.emit(const TurnWaitingInputSignal(deliveryId: 'd1'));
      expect(seat.snapshot.turn, TurnState.waitingInput);

      harness.channel.emit(const TurnCancelledSignal(deliveryId: 'd1'));

      expect(seat.snapshot.turn, TurnState.cancelled);
      expect(harness.channel.cancels, isEmpty);
      final result = await receipt;
      expect(result.state, PromptDeliveryState.completed);
    },
  );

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

  test('duplicate prompt acknowledgements are idempotent', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);

    final receiptFuture = seat.submitPrompt(_prompt('d1', 'hello'));
    await Future<void>.delayed(Duration.zero);
    harness.channel.emit(const PromptAcknowledgedSignal(deliveryId: 'd1'));
    harness.channel.emit(const PromptAcknowledgedSignal(deliveryId: 'd1'));

    expect(
      seat.snapshot.activeDelivery?.state,
      PromptDeliveryState.acknowledged,
    );
    harness.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));
    harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));
    expect((await receiptFuture).state, PromptDeliveryState.completed);
  });

  test('duplicate turn started signals are idempotent', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);

    final receiptFuture = seat.submitPrompt(_prompt('d1', 'hello'));
    await Future<void>.delayed(Duration.zero);
    harness.channel.emit(const PromptAcknowledgedSignal(deliveryId: 'd1'));
    harness.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));
    harness.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));

    expect(seat.snapshot.turn, TurnState.running);
    expect(seat.snapshot.activeDelivery?.state, PromptDeliveryState.running);
    harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));
    await receiptFuture;
  });

  test('duplicate waiting input signals are idempotent', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);

    final receiptFuture = seat.submitPrompt(_prompt('d1', 'hello'));
    await Future<void>.delayed(Duration.zero);
    harness.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));
    harness.channel.emit(const TurnWaitingInputSignal(deliveryId: 'd1'));
    harness.channel.emit(const TurnWaitingInputSignal(deliveryId: 'd1'));

    expect(seat.snapshot.turn, TurnState.waitingInput);
    harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));
    expect((await receiptFuture).state, PromptDeliveryState.completed);
    expect(seat.snapshot.turn, TurnState.completed);
  });

  test('duplicate completion signals are idempotent', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);

    final receiptFuture = seat.submitPrompt(_prompt('d1', 'hello'));
    await Future<void>.delayed(Duration.zero);
    harness.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));
    harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));
    harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));

    expect((await receiptFuture).state, PromptDeliveryState.completed);
    expect(seat.snapshot.turn, TurnState.completed);
    harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));
    expect(seat.snapshot.turn, TurnState.completed);
  });

  test('duplicate cancellation and failure signals are idempotent', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);

    final first = seat.submitPrompt(_prompt('d1', 'hello'));
    await Future<void>.delayed(Duration.zero);
    harness.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));
    final cancel = seat.cancel(seat.snapshot.activeDelivery!);
    harness.channel.emit(const TurnCancelledSignal(deliveryId: 'd1'));
    harness.channel.emit(const TurnCancelledSignal(deliveryId: 'd1'));
    await cancel;
    expect((await first).state, PromptDeliveryState.completed);
    expect(seat.snapshot.turn, TurnState.cancelled);

    final second = seat.submitPrompt(_prompt('d2', 'world'));
    await Future<void>.delayed(Duration.zero);
    harness.channel.emit(const TurnStartedSignal(deliveryId: 'd2'));
    harness.channel.emit(
      const TurnFailedSignal(deliveryId: 'd2', message: 'boom'),
    );
    harness.channel.emit(
      const TurnFailedSignal(deliveryId: 'd2', message: 'boom'),
    );
    expect((await second).state, PromptDeliveryState.failed);
    expect(seat.snapshot.turn, TurnState.failed);
    expect(seat.snapshot.error, 'boom');
  });

  test('delayed auth recovery after close is discarded', () async {
    final harness = _Harness();
    final recovery = _DelayedRecovery();
    final seat = SeatRuntime(
      binding: _binding,
      seat: const SeatRef(sessionId: 's', memberId: 'm'),
      connector: harness.connector,
      recovery: recovery,
      logger: _FakeLogger(),
      eventIngress: _eventIngress(),
      clock: _clock,
      idGenerator: _IdGenerator().call,
    );
    await harness.start(seat);
    final generationBeforeClose = seat.snapshot.generation;

    harness.channel.emit(const AuthRequiredSignal(message: 'login'));
    await Future<void>.delayed(Duration.zero);
    expect(recovery.calls, hasLength(1));

    await seat.close();
    recovery.complete(SeatRecoveryOutcome.recovered);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(harness.connector.channels, hasLength(1));
    expect(seat.snapshot.generation, generationBeforeClose + 1);
    expect(seat.snapshot.lifecycle, SeatLifecycleState.ended);
    expect(seat.snapshot.connection, ConnectionState.closed);
  });

  test(
    'close during reconnect does not install a channel on an ended seat',
    () async {
      final connector = _GatedCloseConnector();
      final seat = SeatRuntime(
        binding: _binding,
        seat: const SeatRef(sessionId: 's', memberId: 'm'),
        connector: connector,
        recovery: _FakeRecovery(),
        logger: _FakeLogger(),
        eventIngress: _eventIngress(),
        clock: _clock,
        idGenerator: _IdGenerator().call,
      );
      final start = seat.start();
      await Future<void>.delayed(Duration.zero);
      connector.channel.emit(const SeatReadySignal());
      await start;

      final reconnect = seat.reconnect();
      await Future<void>.delayed(Duration.zero);
      // reconnect is now blocked inside the old channel's close().
      await seat.close();
      connector.channel.releaseClose();
      await reconnect;

      expect(connector.connectCalls, 1);
      expect(seat.snapshot.lifecycle, SeatLifecycleState.ended);
      expect(seat.snapshot.connection, ConnectionState.closed);
      expect(seat.snapshot.generation, 2);

      connector.channel.emit(const SeatReadySignal());
      await Future<void>.delayed(Duration.zero);
      expect(seat.snapshot.connection, ConnectionState.closed);
      await seat.reconnect();
      expect(connector.connectCalls, 1);
    },
  );

  test('dispose finalizes state even when channel close throws', () async {
    final connector = _ThrowingCloseConnector();
    final logger = _RecordingLogger();
    final seat = SeatRuntime(
      binding: _binding,
      seat: const SeatRef(sessionId: 's', memberId: 'm'),
      connector: connector,
      recovery: _FakeRecovery(),
      logger: logger,
      eventIngress: _eventIngress(),
      clock: _clock,
      idGenerator: _IdGenerator().call,
    );
    final start = seat.start();
    await Future<void>.delayed(Duration.zero);
    connector.channel.emit(const SeatReadySignal());
    await start;

    final receiptFuture = seat.submitPrompt(_prompt('d1', 'hello'));
    await Future<void>.delayed(Duration.zero);

    await seat.dispose();

    expect(seat.snapshot.lifecycle, SeatLifecycleState.disposed);
    expect(connector.channel.closeCalls, 1);
    expect(logger.errors, hasLength(1));
    expect(logger.errors.single, contains('dispose'));
    expect((await receiptFuture).state.isTerminal, isTrue);
    await expectLater(seat.snapshots, emitsDone);
  });

  test('overlapping dispose calls share one completion', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);

    final first = seat.dispose();
    final second = seat.dispose();
    expect(second, same(first));
    await Future.wait([first, second]);

    expect(seat.snapshot.lifecycle, SeatLifecycleState.disposed);
    expect(harness.channel.closeCalls, 1);
    await expectLater(seat.snapshots, emitsDone);
    await seat.dispose();
  });

  test(
    'cancel is a no-op outside an active turn and active delivery',
    () async {
      final harness = _Harness();
      final seat = harness.runtime();
      await harness.start(seat);

      final stale = PromptReceipt(
        deliveryId: 'stale',
        state: PromptDeliveryState.queued,
      );
      await seat.cancel(stale);
      expect(seat.snapshot.turn, TurnState.idle);
      expect(harness.channel.cancels, isEmpty);

      final receiptFuture = seat.submitPrompt(_prompt('d1', 'hello'));
      await Future<void>.delayed(Duration.zero);
      harness.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));
      harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));
      await receiptFuture;
      await seat.cancel(seat.snapshot.activeDelivery!);
      expect(seat.snapshot.turn, TurnState.completed);
      expect(harness.channel.cancels, isEmpty);

      final second = seat.submitPrompt(_prompt('d2', 'world'));
      await Future<void>.delayed(Duration.zero);
      harness.channel.emit(const TurnStartedSignal(deliveryId: 'd2'));
      await seat.cancel(stale);
      expect(seat.snapshot.turn, TurnState.running);
      expect(harness.channel.cancels, isEmpty);
      harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd2'));
      await second;
    },
  );

  test('non-empty idempotency keys are trimmed', () async {
    final harness = _Harness();
    final seat = harness.runtime();
    await harness.start(seat);

    final first = seat.submitPrompt(_prompt(' d1 ', 'hello'));
    await Future<void>.delayed(Duration.zero);
    harness.channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));
    await first;

    final second = await seat.submitPrompt(_prompt('d1', 'hello'));
    expect(second.deliveryId, 'd1');
    expect(harness.channel.submissions, hasLength(1));
    expect(harness.channel.submissions.single.deliveryId, 'd1');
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
    eventIngress = RuntimeEventIngress(
      journal: MemoryEventJournal(),
      publisher: BroadcastEventPublisher(),
      idGenerator: _IdGenerator().call,
      clock: _clock,
    );
  }

  late final _FakeRecovery recovery;
  late final _FakeConnector connector;
  late final RuntimeEventIngress eventIngress;

  /// The most recently connected channel; each connection gets a fresh one.
  _FakeChannel get channel => connector.current;

  SeatRuntime runtime({AgentRuntimeLogger? logger}) => SeatRuntime(
    binding: _binding,
    seat: const SeatRef(sessionId: 's', memberId: 'm'),
    connector: connector,
    recovery: recovery,
    logger: logger ?? _FakeLogger(),
    eventIngress: eventIngress,
    clock: _clock,
    idGenerator: _IdGenerator().call,
  );

  Future<void> start(SeatRuntime seat) async {
    final start = seat.start();
    await Future<void>.delayed(Duration.zero);
    channel.emit(const SeatReadySignal());
    await start;
  }
}

RuntimeEventIngress _eventIngress() => RuntimeEventIngress(
  journal: MemoryEventJournal(),
  publisher: BroadcastEventPublisher(),
  idGenerator: _IdGenerator().call,
  clock: _clock,
);

DateTime _clock() => DateTime.utc(2026, 11, 27);

final _workTarget = WorkTargetRef(
  id: 'local',
  kind: WorkTargetKind.local,
  path: '/work',
  pathStyle: PlanPathStyle.posix,
);

final _launchPlan = LaunchPlan(
  intent: LaunchIntent(
    agentId: const AgentId('fake'),
    seat: const SeatScope(sessionId: 's', memberId: 'm'),
    target: _workTarget,
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.localPipe,
    provider: ProviderSelection(id: 'fake'),
    model: const ModelSelection(id: 'fake', providerId: 'fake'),
    security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.fullAccess),
  ),
  spawn: SpawnPlan(
    executable: 'fake',
    arguments: [],
    environment: {},
    workingDirectory: '/work',
    channelRequirements: const ChannelRequirements(
      requiresPty: false,
      supportsInput: true,
      supportsOutput: true,
      supportsError: true,
    ),
  ),
  config: ApplyPlan(
    workRoot: '/work',
    pathStyle: PlanPathStyle.posix,
    operations: [],
  ),
  protocol: const ProtocolPlan(protocol: AgentProtocol.acp),
  security: SecurityPlan(policy: LaunchSecurityPolicy.fullAccess),
);

final _binding = SeatBinding(
  agentId: _launchPlan.intent.agentId,
  environment: const EnvironmentRevision(
    planeId: 'home',
    revision: 1,
    rootIdentity: '/test-home',
  ),
  workTarget: _workTarget,
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: _launchPlan.digest,
  securityPolicy: LaunchSecurityPolicy.fullAccess,
  launchSnapshot: SeatLaunchSnapshot(
    agentId: _launchPlan.intent.agentId,
    flavorId: 'fake',
    provider: _launchPlan.intent.provider,
    model: _launchPlan.intent.model,
    security: _launchPlan.intent.security,
  ),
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
  final contentController = StreamController<SeatContentEvent>.broadcast(
    sync: true,
  );
  final submissions = <SeatSubmission>[];
  final cancels = <SeatCancelRequest>[];
  bool closed = false;
  bool failNextClose = false;
  int closeCalls = 0;
  void Function(SeatSubmission submission)? onSubmit;

  @override
  Stream<SeatSignal> get signals => controller.stream;

  @override
  Stream<SeatContentEvent> get events => contentController.stream;

  void emit(SeatSignal signal) => controller.add(signal);

  void emitContent(SeatContentEvent content) => contentController.add(content);

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async {
    submissions.add(submission);
    onSubmit?.call(submission);
    return const SeatSubmissionResult(status: SeatSubmissionStatus.submitted);
  }

  @override
  Future<void> cancel(SeatCancelRequest request) async {
    cancels.add(request);
  }

  @override
  Future<void> respond(SeatInteractionResponse response) async {}

  @override
  Future<void> close() async {
    closeCalls++;
    closed = true;
    if (failNextClose) {
      failNextClose = false;
      throw StateError('channel close failed');
    }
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

final class _DelayedRecovery implements SeatRecoveryHandler {
  final calls = <String>[];
  final gate = Completer<SeatRecoveryOutcome>();

  void complete(SeatRecoveryOutcome outcome) => gate.complete(outcome);

  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async {
    calls.add(reason);
    return gate.future;
  }
}

/// Connector whose channel delays close(), so close() can land while
/// reconnect() is waiting to tear down the previous channel.
final class _GatedCloseConnector implements SeatConnector {
  final channel = _GatedCloseChannel();
  int connectCalls = 0;

  @override
  Future<SeatChannel> connect(SeatBinding binding) async {
    connectCalls++;
    return channel;
  }
}

final class _GatedCloseChannel implements SeatChannel {
  final closeGate = Completer<void>();
  final controller = StreamController<SeatSignal>.broadcast(sync: true);

  void releaseClose() {
    if (!closeGate.isCompleted) closeGate.complete();
  }

  void emit(SeatSignal signal) => controller.add(signal);

  @override
  Stream<SeatSignal> get signals => controller.stream;

  @override
  Stream<SeatContentEvent> get events => const Stream.empty();

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async =>
      const SeatSubmissionResult(status: SeatSubmissionStatus.submitted);

  @override
  Future<void> cancel(SeatCancelRequest request) async {}

  @override
  Future<void> respond(SeatInteractionResponse response) async {}

  @override
  Future<void> close() => closeGate.future;
}

final class _ThrowingCloseConnector implements SeatConnector {
  final channel = _FakeChannel()..failNextClose = true;

  @override
  Future<SeatChannel> connect(SeatBinding binding) async => channel;
}

final class _RecordingLogger implements AgentRuntimeLogger {
  final errors = <String>[];

  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {
    errors.add(message);
  }

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}
