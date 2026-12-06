import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/acp_seat_channel_events_support.dart';
import 'support/permission_wire.dart';

Map<String, Object?> _modes({int count = 2}) => {
  'currentModeId': 'default',
  'availableModes': [
    {'id': 'default', 'name': 'Always Ask'},
    if (count > 1) {'id': 'bypassPermissions', 'name': 'Bypass Permissions'},
  ],
};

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

void main() {
  test('full access does not auto-approve behind the agent modes', () async {
    final agent = MockAgent();
    agent.connection.onRequest(
      'initialize',
      (params) async => {'protocolVersion': 1},
    );
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'acp-1', 'modes': _modes()},
    );
    final seat = await attach(
      agent,
      securityPolicy: LaunchSecurityPolicy.fullAccess,
    );

    final outcome = requestPermissionOverWire(
      agent.connection,
      _permissionRequest(),
    );
    final requested = await seat.signals
        .firstWhere((signal) => signal is InteractionRequestedSignal)
        .timeout(testTimeout);
    expect((requested as InteractionRequestedSignal).interaction.id, 'call-1');

    await seat.respond(
      const SeatInteractionResponse(
        interactionId: 'call-1',
        payload: {'optionId': 'allow-once'},
      ),
    );
    final reply = await outcome.timeout(testTimeout);
    expect(reply, isA<acpd.PermissionSelected>());
    expect((reply as acpd.PermissionSelected).optionId, 'allow-once');
  });

  test('without modes full access still auto-approves', () async {
    final agent = MockAgent();
    agent.connection.onRequest(
      'initialize',
      (params) async => {'protocolVersion': 1},
    );
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'acp-1'},
    );
    final seat = await attach(
      agent,
      securityPolicy: LaunchSecurityPolicy.fullAccess,
    );
    final interactions = <SeatSignal>[];
    final sub = seat.signals.listen(interactions.add);
    addTearDown(sub.cancel);

    final reply = await requestPermissionOverWire(
      agent.connection,
      _permissionRequest(),
    ).timeout(testTimeout);

    expect(reply, isA<acpd.PermissionSelected>());
    expect((reply as acpd.PermissionSelected).optionId, 'allow-once');
    expect(interactions.whereType<InteractionRequestedSignal>(), isEmpty);
  });

  test('a single mode is not a choice and keeps the client policy', () async {
    final agent = MockAgent();
    agent.connection.onRequest(
      'initialize',
      (params) async => {'protocolVersion': 1},
    );
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'acp-1', 'modes': _modes(count: 1)},
    );
    final seat = await attach(
      agent,
      securityPolicy: LaunchSecurityPolicy.fullAccess,
    );
    final interactions = <SeatSignal>[];
    final sub = seat.signals.listen(interactions.add);
    addTearDown(sub.cancel);

    final reply = await requestPermissionOverWire(
      agent.connection,
      _permissionRequest(),
    ).timeout(testTimeout);

    expect(reply, isA<acpd.PermissionSelected>());
    expect(interactions.whereType<InteractionRequestedSignal>(), isEmpty);
  });
}
