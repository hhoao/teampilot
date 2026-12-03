import 'dart:async';

import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/acp_seat_channel_events_support.dart';

const _rfdConfig = AcpProtocolConfig(
  sessionCwd: '/work',
  clientCapabilitiesExtensions: {'subagents': <String, Object?>{}},
);

/// Boots a seat that advertises subagents and is inside a live prompt, so
/// private frames are not suppressed as bootstrap replay.
Future<
  ({
    AcpSeatChannel seat,
    List<SeatContentEvent> events,
    Completer<void> release,
  })
>
_liveSeat(MockAgent agent, {AcpProtocolConfig config = _rfdConfig}) async {
  registerHandshake(agent);
  final release = Completer<void>();
  final received = Completer<void>();
  agent.connection.onRequest('session/prompt', (params) async {
    if (!received.isCompleted) received.complete();
    await release.future;
    return {'stopReason': 'end_turn'};
  });
  final seat = await attach(agent, config: config);
  final events = <SeatContentEvent>[];
  final sub = seat.events.listen(events.add);
  addTearDown(sub.cancel);
  await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
  await received.future.timeout(testTimeout);
  return (seat: seat, events: events, release: release);
}

void _notify(
  MockAgent agent, {
  required String sessionId,
  required Map<String, Object?> update,
}) {
  agent.connection.notify(
    'session/update',
    params: {'sessionId': sessionId, 'update': update},
  );
}

Map<String, Object?> _paramsOf(SeatContentEvent event) =>
    (event.payload as ClientNotification).params;

void main() {
  test(
    'an RFD subagent_update announces the child in the private dialect',
    () async {
      final agent = MockAgent();
      final live = await _liveSeat(agent);

      _notify(
        agent,
        sessionId: 'acp-1',
        update: {
          'sessionUpdate': 'subagent_update',
          'sessionId': 'child-1',
          'title': 'Investigator',
          'description': 'Looks into failures',
          'state': {'state': 'running'},
        },
      );
      await waitFor(() => live.events.isNotEmpty);

      expect(live.events, hasLength(1));
      expect(_paramsOf(live.events.single), {
        'sessionUpdate': 'subagent_spawned',
        'subagentSessionId': 'child-1',
        'name': 'Investigator',
        'task': 'Looks into failures',
      });
      live.release.complete();
    },
  );

  test('a child state_update becomes a terminal private frame', () async {
    final agent = MockAgent();
    final live = await _liveSeat(agent);

    _notify(
      agent,
      sessionId: 'acp-1',
      update: {
        'sessionUpdate': 'subagent_update',
        'sessionId': 'child-1',
        'state': {'state': 'running'},
      },
    );
    await waitFor(() => live.events.isNotEmpty);

    _notify(
      agent,
      sessionId: 'child-1',
      update: {
        'sessionUpdate': 'state_update',
        'state': 'idle',
        'stopReason': 'error',
        'error': {'code': -32000, 'message': 'boom'},
      },
    );
    await waitFor(() => live.events.length >= 2);

    expect(_paramsOf(live.events.last), {
      'sessionUpdate': 'subagent_state_update',
      'subagentSessionId': 'child-1',
      'state': 'failed',
    });
    live.release.complete();
  });

  test('a terminal parent snapshot completes the announced child', () async {
    final agent = MockAgent();
    final live = await _liveSeat(agent);

    _notify(
      agent,
      sessionId: 'acp-1',
      update: {
        'sessionUpdate': 'subagent_update',
        'sessionId': 'child-1',
        'title': 'Investigator',
        'state': {'state': 'running'},
      },
    );
    await waitFor(() => live.events.isNotEmpty);

    _notify(
      agent,
      sessionId: 'acp-1',
      update: {
        'sessionUpdate': 'subagent_update',
        'sessionId': 'child-1',
        'title': 'Investigator',
        'state': {'state': 'idle', 'stopReason': 'end_turn'},
      },
    );
    await waitFor(() => live.events.length >= 2);

    expect(live.events, hasLength(2));
    expect(_paramsOf(live.events.first), {
      'sessionUpdate': 'subagent_spawned',
      'subagentSessionId': 'child-1',
      'name': 'Investigator',
    });
    expect(_paramsOf(live.events.last), {
      'sessionUpdate': 'subagent_state_update',
      'subagentSessionId': 'child-1',
      'name': 'Investigator',
      'state': 'completed',
    });
    live.release.complete();
  });

  test(
    'a cleared parent snapshot does not re-announce or end the child',
    () async {
      final agent = MockAgent();
      final live = await _liveSeat(agent);

      _notify(
        agent,
        sessionId: 'acp-1',
        update: {
          'sessionUpdate': 'subagent_update',
          'sessionId': 'child-1',
          'title': 'Investigator',
          'state': {'state': 'running'},
        },
      );
      await waitFor(() => live.events.isNotEmpty);

      _notify(
        agent,
        sessionId: 'acp-1',
        update: {
          'sessionUpdate': 'subagent_update',
          'sessionId': 'child-1',
          'title': 'Investigator',
          'state': null,
        },
      );
      // Barrier: `state: null` clears the parent's snapshot during replay, so it
      // must publish nothing. A later parent chunk proves the clear was handled.
      _notify(
        agent,
        sessionId: 'acp-1',
        update: {
          'sessionUpdate': 'agent_message_chunk',
          'content': {'type': 'text', 'text': 'parent still talking'},
        },
      );
      await waitFor(() => live.events.length >= 2);

      expect(live.events, hasLength(2));
      expect(_paramsOf(live.events.first)['sessionUpdate'], 'subagent_spawned');
      expect(
        live.events.last.payload,
        isA<TextDelta>().having(
          (delta) => delta.text,
          'text',
          'parent still talking',
        ),
      );
      live.release.complete();
    },
  );

  test('child content frames never reach the parent event stream', () async {
    final agent = MockAgent();
    final live = await _liveSeat(agent);

    _notify(
      agent,
      sessionId: 'acp-1',
      update: {'sessionUpdate': 'subagent_update', 'sessionId': 'child-1'},
    );
    await waitFor(() => live.events.isNotEmpty);

    _notify(
      agent,
      sessionId: 'child-1',
      update: {
        'sessionUpdate': 'agent_message_chunk',
        'content': {'type': 'text', 'text': 'child only'},
      },
    );
    _notify(
      agent,
      sessionId: 'child-1',
      update: {'sessionUpdate': 'state_update', 'state': 'running'},
    );
    // Barrier: a parent chunk proves the child frames above were already
    // handled, so a leaked child frame would have landed before it.
    _notify(
      agent,
      sessionId: 'acp-1',
      update: {
        'sessionUpdate': 'agent_message_chunk',
        'content': {'type': 'text', 'text': 'parent barrier'},
      },
    );
    await waitFor(() => live.events.length >= 2);

    expect(live.events, hasLength(2));
    expect(_paramsOf(live.events.first), {
      'sessionUpdate': 'subagent_spawned',
      'subagentSessionId': 'child-1',
    });
    expect(
      live.events.last.payload,
      isA<TextDelta>().having((delta) => delta.text, 'text', 'parent barrier'),
    );
    live.release.complete();
  });

  test('RFD frames are ignored when subagents were not advertised', () async {
    final agent = MockAgent();
    final live = await _liveSeat(
      agent,
      config: const AcpProtocolConfig(sessionCwd: '/work'),
    );

    _notify(
      agent,
      sessionId: 'acp-1',
      update: {
        'sessionUpdate': 'subagent_update',
        'sessionId': 'child-1',
        'title': 'Investigator',
      },
    );
    // Barrier: the parent chunk is published only after the RFD frame above
    // was seen and dropped, so a wrongly published frame would show up first.
    _notify(
      agent,
      sessionId: 'acp-1',
      update: {
        'sessionUpdate': 'agent_message_chunk',
        'content': {'type': 'text', 'text': 'parent only'},
      },
    );
    await waitFor(() => live.events.isNotEmpty);

    expect(live.events, hasLength(1));
    expect(
      live.events.single.payload,
      isA<TextDelta>().having((delta) => delta.text, 'text', 'parent only'),
    );
    live.release.complete();
  });
}
