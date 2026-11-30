import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/acp_seat_channel_events_support.dart';

void main() {
  /// Handshake that advertises `loadSession`, which is what makes an in-place
  /// session switch legal for this agent.
  void registerLoadableHandshake(MockAgent agent) {
    agent.connection.onRequest(
      'initialize',
      (params) async => {
        'protocolVersion': 1,
        'agentCapabilities': {'loadSession': true},
      },
    );
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'acp-1'},
    );
  }

  test('switchSession loads another session and returns its replay', () async {
    final agent = MockAgent();
    registerLoadableHandshake(agent);
    agent.connection.onRequest('session/load', (params) async {
      final id = (params as Map)['sessionId'] as String;
      acpd.AgentContext(agent.connection).sessionUpdate(
        sessionId: id,
        update: acpd.UserMessageChunk(
          chunk: chunk(acpd.TextContentBlock(text: 'replay of $id')),
        ),
      );
      return {'sessionId': id};
    });

    final seat = await attach(agent);
    final live = <SeatContentEvent>[];
    final liveSub = seat.events.listen(live.add);
    addTearDown(liveSub.cancel);
    final ready = seat.signals
        .where((signal) => signal is SeatReadySignal)
        .map((signal) => signal as SeatReadySignal)
        .firstWhere((signal) => signal.nativeSessionId == 'acp-2');

    final replay = await seat.switchSession('acp-2');

    expect(replay, hasLength(1));
    expect((replay.single.payload as UserTextDelta).text, 'replay of acp-2');
    // The replay is returned, not published: the caller replaces its
    // transcript atomically instead of appending the other branch's rows.
    expect(live, isEmpty);
    // The seat binding follows the session the channel now owns.
    expect((await ready.timeout(testTimeout)).nativeSessionId, 'acp-2');
  });

  test('switchSession refuses when the agent cannot load sessions', () async {
    final agent = MockAgent();
    registerHandshake(agent);

    final seat = await attach(agent);

    await expectLater(
      seat.switchSession('acp-2'),
      throwsA(isA<StateError>()),
    );
  });

  test('switchSession refuses while a prompt turn is in flight', () async {
    final agent = MockAgent();
    registerLoadableHandshake(agent);
    agent.connection.onRequest(
      'session/prompt',
      (params) => Completer<Object?>().future,
    );

    final seat = await attach(agent);
    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));

    await expectLater(
      seat.switchSession('acp-2'),
      throwsA(isA<StateError>()),
    );
  });

  test(
    'switchSession refuses when a duplicate load retires the session',
    () async {
      // Agents such as qoder retire the session on a duplicate `session/load`,
      // so the capability has to veto the switch before any request is sent.
      final agent = MockAgent();
      registerLoadableHandshake(agent);
      var loads = 0;
      agent.connection.onRequest('session/load', (params) async {
        loads++;
        return {'sessionId': (params as Map)['sessionId']};
      });

      final seat = await attach(
        agent,
        config: const AcpProtocolConfig(
          sessionCwd: '/work',
          supportsInPlaceSessionLoad: false,
        ),
      );

      expect(seat.canSwitchSession, isFalse);
      await expectLater(
        seat.switchSession('acp-2'),
        throwsA(isA<StateError>()),
      );
      expect(loads, 0);
    },
  );
}
