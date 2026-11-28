import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/acp_seat_channel_events_support.dart';

void main() {
  test(
    'auth failure remains a SeatSignal without typed auth content',
    () async {
      final agent = MockAgent();
      registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        throw acpd.RpcError.fromCode(acpd.ErrorCode.authRequired);
      });

      final seat = await attach(agent);
      final events = <SeatContentEvent>[];
      final eventSub = seat.events.listen(events.add);
      addTearDown(eventSub.cancel);
      final failed = seat.signals.firstWhere(
        (signal) => signal is TurnFailedSignal,
      );

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      await failed.timeout(testTimeout);

      expect(events, isEmpty);
    },
  );
  test('user message chunks remain user content', () async {
    final agent = MockAgent();
    registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      acpd.AgentContext(agent.connection).sessionUpdate(
        sessionId: 'acp-1',
        update: acpd.UserMessageChunk(
          chunk: chunk(const acpd.TextContentBlock(text: 'restored prompt')),
        ),
      );
      return {'stopReason': 'end_turn'};
    });

    final seat = await attach(agent);
    final event = seat.events.first;
    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));

    expect(
      (await event.timeout(testTimeout)).payload,
      const UserTextDelta('restored prompt'),
    );
  });

  test(
    'stop metadata translation turns a nominal completion into failure',
    () async {
      final agent = MockAgent();
      registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        return {
          'stopReason': 'refusal',
          '_meta': {'agent/error': 'Sign in to continue'},
        };
      });

      final seat = await attach(
        agent,
        config: const AcpProtocolConfig(
          sessionCwd: '/work',
          translateStopMeta: translateStopMeta,
        ),
      );
      final failed = seat.signals.firstWhere(
        (signal) => signal is TurnFailedSignal,
      );
      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));

      expect(
        ((await failed.timeout(testTimeout)) as TurnFailedSignal).message,
        'Sign in to continue',
      );
    },
  );

  test('translated auth failures emit AuthRequiredSignal once', () async {
    final agent = MockAgent();
    registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      return {
        'stopReason': 'refusal',
        '_meta': {'agent/error': 'Sign in to continue'},
      };
    });

    final seat = await attach(
      agent,
      config: const AcpProtocolConfig(
        sessionCwd: '/work',
        translateStopMeta: translateStopMeta,
        isAuthRequiredStop: isAuthRequiredStop,
      ),
    );
    final signals = <SeatSignal>[];
    final signalSub = seat.signals.listen(signals.add);
    addTearDown(signalSub.cancel);

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
    await seat.signals
        .firstWhere((signal) => signal is TurnFailedSignal)
        .timeout(testTimeout);
    await Future<void>.delayed(Duration.zero);

    expect(signals.whereType<AuthRequiredSignal>(), hasLength(1));
    expect(
      (signals.whereType<TurnFailedSignal>().single).message,
      'Sign in to continue',
    );
  });

  test(
    'private out-of-turn completion is published as typed content',
    () async {
      final agent = MockAgent();
      registerHandshake(agent);
      final seat = await attach(
        agent,
        config: const AcpProtocolConfig(
          sessionCwd: '/work',
          translateOutOfTurnRunEnd: translateOutOfTurn,
        ),
      );
      final event = seat.events.first;

      agent.connection.notify(
        'session/update',
        params: const {
          'sessionId': 'acp-1',
          'update': {'sessionUpdate': 'session_end'},
        },
      );

      expect(
        (await event.timeout(testTimeout)).payload,
        const OutOfTurnRunEnded(reason: 'end_turn'),
      );
    },
  );

  test(
    'cancel waits briefly before abandoning an unresponsive prompt',
    () async {
      final agent = MockAgent();
      registerHandshake(agent);
      agent.connection.onRequest(
        'session/prompt',
        (params) => Completer<Object?>().future,
      );
      final seat = await attach(
        agent,
        config: const AcpProtocolConfig(
          sessionCwd: '/work',
          cancelStopGrace: Duration(milliseconds: 30),
        ),
      );
      final cancelled = seat.signals.firstWhere(
        (signal) => signal is TurnCancelledSignal,
      );
      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      final stopwatch = Stopwatch()..start();

      await seat.cancel(const SeatCancelRequest(deliveryId: 'd1'));
      await cancelled.timeout(testTimeout);

      expect(
        stopwatch.elapsed,
        greaterThanOrEqualTo(const Duration(milliseconds: 25)),
      );
    },
  );
}
