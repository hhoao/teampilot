import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/acp_seat_channel_events_support.dart';

Map<String, Object?> _modes({String current = 'default'}) => {
  'currentModeId': current,
  'availableModes': [
    {'id': 'default', 'name': 'Default'},
    {'id': 'plan', 'name': 'Plan', 'description': 'Read-only planning'},
  ],
};

void main() {
  test('session/new modes are exposed and set_mode switches them', () async {
    final agent = MockAgent();
    Object? setModeParams;
    agent.connection.onRequest(
      'initialize',
      (params) async => {'protocolVersion': 1},
    );
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'acp-1', 'modes': _modes()},
    );
    agent.connection.onRequest('session/set_mode', (params) async {
      setModeParams = params;
      return <String, Object?>{};
    });

    final seat = await attach(agent);

    expect(seat.modeState?.currentModeId, 'default');
    expect(
      seat.modeState?.availableModes.map((mode) => mode.id),
      ['default', 'plan'],
    );

    await seat.setMode('plan');

    final params = setModeParams! as Map<String, Object?>;
    expect(params['sessionId'], 'acp-1');
    expect(params['modeId'], 'plan');
    expect(seat.modeState?.currentModeId, 'plan');
    expect(seat.modeState?.availableModes, hasLength(2));
  });

  test('an unknown mode is rejected without a request', () async {
    final agent = MockAgent();
    var setModeCalls = 0;
    agent.connection.onRequest(
      'initialize',
      (params) async => {'protocolVersion': 1},
    );
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'acp-1', 'modes': _modes()},
    );
    agent.connection.onRequest('session/set_mode', (params) async {
      setModeCalls++;
      return <String, Object?>{};
    });

    final seat = await attach(agent);

    await expectLater(seat.setMode('nope'), throwsArgumentError);
    expect(setModeCalls, 0);
    expect(seat.modeState?.currentModeId, 'default');
  });

  test('current_mode_update moves the id and keeps the list', () async {
    final agent = MockAgent();
    agent.connection.onRequest(
      'initialize',
      (params) async => {'protocolVersion': 1},
    );
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'acp-1', 'modes': _modes()},
    );

    final seat = await attach(agent);
    final events = <SeatContentEvent>[];
    final sub = seat.events.listen(events.add);
    addTearDown(sub.cancel);

    acpd.AgentContext(agent.connection).sessionUpdate(
      sessionId: 'acp-1',
      update: acpd.CurrentModeSessionUpdate(currentModeId: 'plan'),
    );
    await waitFor(() => events.isNotEmpty);

    expect(events.single.payload, const CurrentModeUpdated('plan'));
    expect(seat.modeState?.currentModeId, 'plan');
    expect(
      seat.modeState?.availableModes.map((mode) => mode.id),
      ['default', 'plan'],
    );
  });

  test('an agent without modes reports none and refuses set_mode', () async {
    final agent = MockAgent();
    registerHandshake(agent);

    final seat = await attach(agent);

    expect(seat.modeState, isNull);
    await expectLater(seat.setMode('plan'), throwsStateError);
  });
}
