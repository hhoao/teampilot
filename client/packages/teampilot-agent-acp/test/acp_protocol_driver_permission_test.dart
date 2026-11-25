import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/pair_byte_channel.dart';

void main() {
  test(
    'ask policy holds the ACP permission until respond completes it',
    () async {
      final agent = MockAgent();
      final seen = <acpd.RequestPermissionOutcome>[];
      _registerAgent(agent, seen);

      final channel = PairByteChannel(agent.clientTransport);
      final seat = await _attach(channel, LaunchSecurityPolicy.ask);
      final signals = <SeatSignal>[];
      final sub = seat.signals.listen(signals.add);
      await Future<void>.delayed(Duration.zero);

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final requested = signals
          .whereType<InteractionRequestedSignal>()
          .single
          .interaction;
      expect(requested.id, 'call-1');
      expect(requested.kind, SeatInteractionKind.permission);
      expect(requested.options.map((option) => option.kind), [
        SeatInteractionOptionKind.allowOnce,
        SeatInteractionOptionKind.rejectOnce,
      ]);

      await seat.respond(
        const SeatInteractionResponse(
          interactionId: 'call-1',
          payload: {'optionId': 'allow-once'},
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(seen.single, isA<acpd.PermissionSelected>());
      expect((seen.single as acpd.PermissionSelected).optionId, 'allow-once');
      expect(
        signals.whereType<InteractionResolvedSignal>().single.interactionId,
        'call-1',
      );

      await sub.cancel();
      await seat.close();
      await agent.close();
    },
  );

  test('cancel resolves a pending permission and unblocks the agent', () async {
    final agent = MockAgent();
    final permissionOutcome = Completer<acpd.RequestPermissionOutcome>();
    final cancels = <Object?>[];
    _registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      final outcome = await acpd.AgentContext(
        agent.connection,
      ).requestPermission(_permissionRequest());
      if (!permissionOutcome.isCompleted) permissionOutcome.complete(outcome);
      return {'stopReason': 'cancelled'};
    });
    agent.connection.onNotification('session/cancel', (params) async {
      cancels.add(params);
    });

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await _attach(channel, LaunchSecurityPolicy.ask);
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    addTearDown(() async {
      await sub.cancel();
      await seat.close();
      await agent.close();
    });
    final requested = seat.signals.firstWhere(
      (signal) => signal is InteractionRequestedSignal,
    );
    final resolved = seat.signals.firstWhere(
      (signal) => signal is InteractionResolvedSignal,
    );
    final cancelled = seat.signals.firstWhere(
      (signal) => signal is TurnCancelledSignal,
    );

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
    expect(
      ((await requested.timeout(_testTimeout)) as InteractionRequestedSignal)
          .interaction
          .id,
      'call-1',
    );

    await seat.cancel(const SeatCancelRequest(deliveryId: 'd1'));

    expect(
      ((await resolved.timeout(_testTimeout)) as InteractionResolvedSignal)
          .interactionId,
      'call-1',
    );
    expect(
      await permissionOutcome.future.timeout(_testTimeout),
      isA<acpd.PermissionCancelled>(),
    );
    expect(
      ((await cancelled.timeout(_testTimeout)) as TurnCancelledSignal)
          .deliveryId,
      'd1',
    );
    expect(cancels, hasLength(1));
    expect(signals.whereType<InteractionResolvedSignal>(), hasLength(1));
  });

  test('turn failure resolves a pending permission', () async {
    final agent = MockAgent();
    final permissionOutcome = Completer<acpd.RequestPermissionOutcome>();
    final permissionOutcomeFuture = permissionOutcome.future
        .then<acpd.RequestPermissionOutcome?>(
          (outcome) => outcome,
          onError: (Object _) => null,
        );
    _registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      unawaited(
        acpd.AgentContext(agent.connection)
            .requestPermission(_permissionRequest())
            .then<void>(
              (outcome) {
                if (!permissionOutcome.isCompleted) {
                  permissionOutcome.complete(outcome);
                }
              },
              onError: (Object error, StackTrace stackTrace) {
                if (!permissionOutcome.isCompleted) {
                  permissionOutcome.completeError(error, stackTrace);
                }
              },
            ),
      );
      throw acpd.RpcError.fromCode(acpd.ErrorCode.internalError);
    });

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await _attach(channel, LaunchSecurityPolicy.ask);
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    addTearDown(() async {
      await sub.cancel();
      await seat.close();
      await agent.close();
    });
    final requested = seat.signals.firstWhere(
      (signal) => signal is InteractionRequestedSignal,
    );
    final resolved = seat.signals.firstWhere(
      (signal) => signal is InteractionResolvedSignal,
    );
    final failed = seat.signals.firstWhere(
      (signal) => signal is TurnFailedSignal,
    );

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
    await requested.timeout(_testTimeout);
    await failed.timeout(_testTimeout);

    expect(
      ((await resolved.timeout(_testTimeout)) as InteractionResolvedSignal)
          .interactionId,
      'call-1',
    );
    expect(
      await permissionOutcomeFuture.timeout(_testTimeout),
      isA<acpd.PermissionCancelled>(),
    );
    expect(signals.whereType<InteractionResolvedSignal>(), hasLength(1));
  });

  test(
    'close resolves a pending permission and publishes resolution',
    () async {
      final agent = MockAgent();
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) {
        unawaited(
          acpd.AgentContext(agent.connection)
              .requestPermission(_permissionRequest())
              .then<void>((_) {}, onError: (Object _, StackTrace __) {}),
        );
        return Completer<Object?>().future;
      });

      final channel = PairByteChannel(agent.clientTransport);
      final seat = await _attach(channel, LaunchSecurityPolicy.ask);
      final signals = <SeatSignal>[];
      final sub = seat.signals.listen(signals.add);
      addTearDown(() async {
        await sub.cancel();
        await seat.close();
        await agent.close();
      });
      final requested = seat.signals.firstWhere(
        (signal) => signal is InteractionRequestedSignal,
      );
      final resolved = seat.signals.firstWhere(
        (signal) => signal is InteractionResolvedSignal,
      );

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      await requested.timeout(_testTimeout);
      await seat.close();

      expect(
        ((await resolved.timeout(_testTimeout)) as InteractionResolvedSignal)
            .interactionId,
        'call-1',
      );
      expect(signals.whereType<InteractionResolvedSignal>(), hasLength(1));
    },
  );

  test('full access auto-selects allowOnce without an interaction', () async {
    final agent = MockAgent();
    final seen = <acpd.RequestPermissionOutcome>[];
    _registerAgent(agent, seen);

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await _attach(channel, LaunchSecurityPolicy.fullAccess);
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    await Future<void>.delayed(Duration.zero);

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(signals.whereType<InteractionRequestedSignal>(), isEmpty);
    expect(seen.single, isA<acpd.PermissionSelected>());
    expect((seen.single as acpd.PermissionSelected).optionId, 'allow-once');

    await sub.cancel();
    await seat.close();
    await agent.close();
  });
}

const _testTimeout = Duration(seconds: 2);

void _registerHandshake(MockAgent agent) {
  agent.connection.onRequest(
    'initialize',
    (params) async => {'protocolVersion': 1},
  );
  agent.connection.onRequest(
    'session/new',
    (params) async => {'sessionId': 'acp-1'},
  );
}

void _registerAgent(MockAgent agent, List<acpd.RequestPermissionOutcome> seen) {
  _registerHandshake(agent);
  agent.connection.onRequest('session/prompt', (params) async {
    final context = acpd.AgentContext(agent.connection);
    final outcome = await context.requestPermission(_permissionRequest());
    seen.add(outcome);
    return {'stopReason': 'end_turn'};
  });
}

acpd.RequestPermissionRequest _permissionRequest() =>
    acpd.RequestPermissionRequest(
      sessionId: 'acp-1',
      toolCall: const acpd.ToolCallUpdate(
        toolCallId: 'call-1',
        title: 'write file',
        status: acpd.ToolCallStatus.pending,
      ),
      options: const [
        acpd.PermissionOption(
          optionId: 'allow-once',
          name: 'Allow once',
          kind: acpd.PermissionOptionKind.allowOnce,
        ),
        acpd.PermissionOption(
          optionId: 'reject-once',
          name: 'Reject',
          kind: acpd.PermissionOptionKind.rejectOnce,
        ),
      ],
    );

Future<SeatChannel> _attach(ByteChannel channel, LaunchSecurityPolicy policy) =>
    AcpProtocolDriver(const AcpProtocolConfig(sessionCwd: '/work')).attach(
      channel,
      ProtocolSessionContext(
        protocol: AgentProtocol.acp,
        launchPlanDigest: 'digest',
        securityPolicy: policy,
      ),
    );
