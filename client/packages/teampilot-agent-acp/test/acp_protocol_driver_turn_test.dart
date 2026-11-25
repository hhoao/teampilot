import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/pair_byte_channel.dart';

void main() {
  test('prompt acknowledges starts and completes a turn', () async {
    final agent = MockAgent();
    final prompts = <List<acpd.ContentBlock>>[];
    agent.connection.onRequest(
      'initialize',
      (params) async => {'protocolVersion': 1},
    );
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'acp-1'},
    );
    agent.connection.onRequest('session/prompt', (params) async {
      prompts.add(
        acpd.PromptRequest.fromJson(
          Map<String, Object?>.from(params as Map),
        ).prompt,
      );
      return {'stopReason': 'end_turn'};
    });

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await _attach(channel);
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    await Future<void>.delayed(Duration.zero);

    final result = await seat.submit(
      const SeatSubmission(deliveryId: 'd1', text: 'hello'),
    );
    // The in-memory byte transport hands the prompt to the peer on the next
    // event-loop turn; yield once so dispatch and its reply are observable.
    await Future<void>.delayed(Duration.zero);

    expect(result.status, SeatSubmissionStatus.submitted);
    expect(result.nativeRequestId, isNotNull);
    expect(prompts.single.single, isA<acpd.TextContentBlock>());
    expect((prompts.single.single as acpd.TextContentBlock).text, 'hello');
    expect(
      signals.whereType<PromptAcknowledgedSignal>().single.deliveryId,
      'd1',
    );
    expect(signals.whereType<TurnStartedSignal>().single.deliveryId, 'd1');
    expect(signals.whereType<TurnCompletedSignal>().single.deliveryId, 'd1');

    await sub.cancel();
    await seat.close();
    await agent.close();
  });

  test('cancel sends session/cancel and emits turn cancelled', () async {
    final agent = MockAgent();
    final gate = Completer<acpd.PromptResponse>();
    final cancels = <Object?>[];
    agent.connection.onRequest(
      'initialize',
      (params) async => {'protocolVersion': 1},
    );
    agent.connection.onRequest(
      'session/new',
      (params) async => {'sessionId': 'acp-1'},
    );
    agent.connection.onRequest('session/prompt', (params) async {
      await gate.future;
      return {'stopReason': 'end_turn'};
    });
    agent.connection.onNotification('session/cancel', (params) async {
      cancels.add(params);
    });

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await _attach(channel);
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    await Future<void>.delayed(Duration.zero);

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'long'));
    await Future<void>.delayed(Duration.zero);
    await seat.cancel(const SeatCancelRequest(deliveryId: 'd1'));
    await Future<void>.delayed(Duration.zero);

    expect(cancels, hasLength(1));
    expect(signals.whereType<TurnCancelledSignal>().single.deliveryId, 'd1');

    gate.complete(
      const acpd.PromptResponse(stopReason: acpd.StopReason.endTurn),
    );
    await Future<void>.delayed(Duration.zero);

    await sub.cancel();
    await seat.close();
    await agent.close();
  });

  test(
    'auth-required prompt error emits auth required and failed turn',
    () async {
      final agent = MockAgent();
      agent.connection.onRequest(
        'initialize',
        (params) async => {'protocolVersion': 1},
      );
      agent.connection.onRequest(
        'session/new',
        (params) async => {'sessionId': 'acp-1'},
      );
      agent.connection.onRequest('session/prompt', (params) async {
        throw acpd.RpcError.fromCode(acpd.ErrorCode.authRequired);
      });

      final channel = PairByteChannel(agent.clientTransport);
      final seat = await _attach(channel);
      final signals = <SeatSignal>[];
      final sub = seat.signals.listen(signals.add);
      await Future<void>.delayed(Duration.zero);

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'hi'));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(signals.whereType<AuthRequiredSignal>(), hasLength(1));
      expect(
        signals.whereType<TurnFailedSignal>().single.message,
        contains('Authentication required'),
      );

      await sub.cancel();
      await seat.close();
      await agent.close();
    },
  );
}

Future<SeatChannel> _attach(ByteChannel channel) =>
    AcpProtocolDriver(const AcpProtocolConfig(sessionCwd: '/work')).attach(
      channel,
      const ProtocolSessionContext(
        protocol: AgentProtocol.acp,
        launchPlanDigest: 'digest',
        securityPolicy: LaunchSecurityPolicy.ask,
      ),
    );
