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

void _registerAgent(MockAgent agent, List<acpd.RequestPermissionOutcome> seen) {
  agent.connection.onRequest(
    'initialize',
    (params) async => {'protocolVersion': 1},
  );
  agent.connection.onRequest(
    'session/new',
    (params) async => {'sessionId': 'acp-1'},
  );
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
