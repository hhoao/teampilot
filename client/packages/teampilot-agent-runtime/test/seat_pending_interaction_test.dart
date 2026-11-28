import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide RuntimeEventIngress;
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/runtime_event_test_support.dart';

void main() {
  test(
    'requested interaction is stored and resolved signal clears it',
    () async {
      final connector = _Connector();
      final seat = _runtime(connector);
      final start = seat.start();
      await Future<void>.delayed(Duration.zero);
      connector.channel.emit(const SeatReadySignal());
      await start;
      await Future<void>.delayed(Duration.zero);

      expect(seat.snapshot.pendingInteraction, isNull);
      connector.channel.emit(const InteractionRequestedSignal(_interaction));
      await Future<void>.delayed(Duration.zero);
      expect(seat.snapshot.pendingInteraction, _interaction);

      connector.channel.emit(
        const InteractionResolvedSignal(interactionId: 'call-1'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(seat.snapshot.pendingInteraction, isNull);
    },
  );

  test('close clears a pending interaction', () async {
    final connector = _Connector();
    final seat = _runtime(connector);
    final start = seat.start();
    await Future<void>.delayed(Duration.zero);
    connector.channel.emit(const SeatReadySignal());
    await start;

    connector.channel.emit(const InteractionRequestedSignal(_interaction));
    await Future<void>.delayed(Duration.zero);
    expect(seat.snapshot.pendingInteraction, _interaction);

    await seat.close();
    expect(seat.snapshot.pendingInteraction, isNull);
  });

  test('connection lost clears a pending interaction', () async {
    final connector = _Connector();
    final seat = _runtime(connector);
    final start = seat.start();
    await Future<void>.delayed(Duration.zero);
    connector.channel.emit(const SeatReadySignal());
    await start;

    connector.channel.emit(const InteractionRequestedSignal(_interaction));
    await Future<void>.delayed(Duration.zero);
    connector.channel.emit(const ConnectionLostSignal(message: 'down'));
    await Future<void>.delayed(Duration.zero);
    expect(seat.snapshot.pendingInteraction, isNull);

    await seat.close();
  });

  test(
    'terminal turn signals clear a pending interaction defensively',
    () async {
      final terminals = <SeatSignal>[
        const TurnCompletedSignal(deliveryId: 'd1'),
        const TurnCancelledSignal(deliveryId: 'd1'),
        const TurnFailedSignal(deliveryId: 'd1', message: 'boom'),
      ];

      for (final terminal in terminals) {
        final connector = _Connector();
        final seat = _runtime(connector);
        final start = seat.start();
        await Future<void>.delayed(Duration.zero);
        connector.channel.emit(const SeatReadySignal());
        await start;

        final receipt = seat.submitPrompt(
          const PromptRequest(
            seat: SeatRef(sessionId: 's', memberId: 'm'),
            text: 'go',
            idempotencyKey: 'd1',
          ),
        );
        await Future<void>.delayed(Duration.zero);
        connector.channel.emit(const TurnStartedSignal(deliveryId: 'd1'));
        connector.channel.emit(const InteractionRequestedSignal(_interaction));
        await Future<void>.delayed(Duration.zero);
        expect(seat.snapshot.pendingInteraction, _interaction);

        connector.channel.emit(terminal);
        await Future<void>.delayed(Duration.zero);

        expect(
          seat.snapshot.pendingInteraction,
          isNull,
          reason: '${terminal.runtimeType} must clear a stale interaction',
        );
        await receipt;
        await seat.close();
      }
    },
  );

  test(
    'connection lost publishes a cleared snapshot even when connection state is unchanged',
    () async {
      final connector = _Connector();
      final seat = _runtime(connector);
      final snapshots = <SeatSnapshot>[];
      final subscription = seat.snapshots.listen(snapshots.add);
      addTearDown(() async {
        await subscription.cancel();
        await seat.dispose();
      });

      // No SeatReadySignal: connection stays `connecting`, which is outside
      // the ConnectionLostSignal connection-state guard.
      final start = seat.start();
      await start;
      await Future<void>.delayed(Duration.zero);
      expect(seat.snapshot.connection, ConnectionState.connecting);

      connector.channel.emit(const InteractionRequestedSignal(_interaction));
      await Future<void>.delayed(Duration.zero);
      expect(seat.snapshot.pendingInteraction, _interaction);
      snapshots.clear();

      connector.channel.emit(const ConnectionLostSignal(message: 'down'));
      await Future<void>.delayed(Duration.zero);

      expect(seat.snapshot.pendingInteraction, isNull);
      expect(seat.snapshot.connection, ConnectionState.connecting);
      expect(snapshots, hasLength(1));
      expect(snapshots.single.pendingInteraction, isNull);
    },
  );
}

const _interaction = SeatInteraction(
  id: 'call-1',
  kind: SeatInteractionKind.permission,
  title: 'write file',
  options: [
    SeatInteractionOption(
      id: 'allow-once',
      label: 'Allow once',
      kind: SeatInteractionOptionKind.allowOnce,
    ),
  ],
);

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
    security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.ask),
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
  security: SecurityPlan(policy: LaunchSecurityPolicy.ask),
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
  securityPolicy: LaunchSecurityPolicy.ask,
  launchSnapshot: SeatLaunchSnapshot(
    agentId: _launchPlan.intent.agentId,
    flavorId: 'fake',
    provider: _launchPlan.intent.provider,
    model: _launchPlan.intent.model,
    security: _launchPlan.intent.security,
  ),
);

SeatRuntime _runtime(_Connector connector) => SeatRuntime(
  binding: _binding,
  seat: const SeatRef(sessionId: 's', memberId: 'm'),
  connector: connector,
  recovery: _Recovery(),
  logger: _Logger(),
  eventIngress: _eventIngress(),
  clock: _clock,
  idGenerator: () => 'd1',
);

RuntimeEventIngress _eventIngress() => RuntimeEventIngress(
  journal: MemoryEventJournal(),
  publisher: BroadcastEventPublisher(),
  idGenerator: () => 'unused',
  clock: _clock,
);

DateTime _clock() => DateTime.utc(2026, 11, 27);

final class _Connector implements SeatConnector {
  final channel = _Channel();

  @override
  Future<SeatChannel> connect(SeatBinding binding) async => channel;
}

final class _Channel implements SeatChannel {
  final controller = StreamController<SeatSignal>.broadcast(sync: true);

  @override
  Stream<SeatSignal> get signals => controller.stream;

  @override
  Stream<SeatContentEvent> get events => const Stream.empty();

  void emit(SeatSignal signal) => controller.add(signal);

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async =>
      const SeatSubmissionResult(status: SeatSubmissionStatus.submitted);

  @override
  Future<void> cancel(SeatCancelRequest request) async {}

  @override
  Future<void> respond(SeatInteractionResponse response) async {}

  @override
  Future<void> close() async {}
}

final class _Recovery implements SeatRecoveryHandler {
  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async => SeatRecoveryOutcome.recovered;
}

final class _Logger implements AgentRuntimeLogger {
  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}
