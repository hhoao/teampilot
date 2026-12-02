import 'dart:async';

import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/acp_seat_channel_events_support.dart';

AcpSessionUpdateRoute _route(Map<String, Object?> update) {
  final meta = update['_meta'];
  if (meta is! Map || meta['test/child'] != true) {
    return (drop: false, privateFrame: null);
  }
  if (update['sessionUpdate'] == 'test/lifecycle') {
    return (
      drop: false,
      privateFrame: const {
        'sessionUpdate': 'subagent_spawned',
        'subagentSessionId': 'agent-x',
      },
    );
  }
  return (drop: true, privateFrame: null);
}

void main() {
  test('routing drops child frames and publishes private frames', () async {
    final agent = MockAgent();
    registerHandshake(agent);
    final release = Completer<void>();
    final received = Completer<void>();
    agent.connection.onRequest('session/prompt', (params) async {
      if (!received.isCompleted) received.complete();
      await release.future;
      return {'stopReason': 'end_turn'};
    });

    final seat = await attach(
      agent,
      config: const AcpProtocolConfig(
        sessionCwd: '/work',
        routeSessionUpdate: _route,
      ),
    );
    final events = <SeatContentEvent>[];
    final sub = seat.events.listen(events.add);
    addTearDown(sub.cancel);

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'hi'));
    await received.future.timeout(testTimeout);

    agent.connection.notify(
      'session/update',
      params: {
        'sessionId': 'acp-1',
        'update': {
          'sessionUpdate': 'agent_message_chunk',
          'content': {'type': 'text', 'text': 'child'},
          '_meta': {'test/child': true},
        },
      },
    );
    agent.connection.notify(
      'session/update',
      params: {
        'sessionId': 'acp-1',
        'update': {
          'sessionUpdate': 'test/lifecycle',
          '_meta': {'test/child': true},
        },
      },
    );
    agent.connection.notify(
      'session/update',
      params: {
        'sessionId': 'acp-1',
        'update': {
          'sessionUpdate': 'agent_message_chunk',
          'content': {'type': 'text', 'text': 'kept'},
        },
      },
    );

    await waitFor(() => events.length >= 2);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(events, hasLength(2));
    final notification = events.first.payload;
    expect(notification, isA<ClientNotification>());
    expect(
      (notification as ClientNotification).params,
      const {
        'sessionUpdate': 'subagent_spawned',
        'subagentSessionId': 'agent-x',
      },
    );
    expect(events.map((event) => event.payload), [
      isA<ClientNotification>(),
      const TextDelta('kept'),
    ]);

    release.complete();
  });
}
