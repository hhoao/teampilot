import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/pair_byte_channel.dart';

void main() {
  test('submit returns before the agent accepts the prompt', () async {
    final agent = MockAgent();
    final releaseUpdate = Completer<void>();
    final responseGate = Completer<acpd.PromptResponse>();
    final promptReceived = Completer<void>();
    final prompts = <List<acpd.ContentBlock>>[];
    final context = acpd.AgentContext(agent.connection);
    _registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      prompts.add(
        acpd.PromptRequest.fromJson(
          Map<String, Object?>.from(params as Map),
        ).prompt,
      );
      if (!promptReceived.isCompleted) promptReceived.complete();
      await releaseUpdate.future;
      context.sessionUpdate(
        sessionId: 'acp-1',
        update: acpd.AgentMessageChunk(
          chunk: const acpd.ContentChunk(
            content: acpd.TextContentBlock(text: 'working'),
          ),
        ),
      );
      await responseGate.future;
      return {'stopReason': 'end_turn'};
    });

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await _attach(channel);
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    addTearDown(() async {
      await sub.cancel();
      await seat.close();
      await agent.close();
    });
    final acknowledged = _next<PromptAcknowledgedSignal>(seat);
    final started = _next<TurnStartedSignal>(seat);
    final completed = _next<TurnCompletedSignal>(seat);

    final submitted = seat.submit(
      const SeatSubmission(deliveryId: 'd1', text: 'hello'),
    );
    final result = await submitted.timeout(_testTimeout);
    await promptReceived.future.timeout(_testTimeout);

    expect(result.status, SeatSubmissionStatus.submitted);
    expect(result.nativeRequestId, isNotNull);
    expect(prompts.single.single, isA<acpd.TextContentBlock>());
    expect((prompts.single.single as acpd.TextContentBlock).text, 'hello');
    expect(signals.whereType<PromptAcknowledgedSignal>(), isEmpty);
    expect(signals.whereType<TurnStartedSignal>(), isEmpty);

    releaseUpdate.complete();
    expect((await acknowledged.timeout(_testTimeout)).deliveryId, 'd1');
    expect((await started.timeout(_testTimeout)).deliveryId, 'd1');
    expect(signals.whereType<TurnCompletedSignal>(), isEmpty);

    // A second update must not duplicate the lifecycle signals.
    context.sessionUpdate(
      sessionId: 'acp-1',
      update: acpd.AgentMessageChunk(
        chunk: const acpd.ContentChunk(
          content: acpd.TextContentBlock(text: 'more'),
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(signals.whereType<PromptAcknowledgedSignal>(), hasLength(1));
    expect(signals.whereType<TurnStartedSignal>(), hasLength(1));

    responseGate.complete(
      const acpd.PromptResponse(stopReason: acpd.StopReason.endTurn),
    );
    expect((await completed.timeout(_testTimeout)).deliveryId, 'd1');
  });

  test(
    'a session update for another session does not start the turn',
    () async {
      final agent = MockAgent();
      final responseGate = Completer<acpd.PromptResponse>();
      final updateSent = Completer<void>();
      final context = acpd.AgentContext(agent.connection);
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        context.sessionUpdate(
          sessionId: 'other-session',
          update: acpd.AgentMessageChunk(
            chunk: const acpd.ContentChunk(
              content: acpd.TextContentBlock(text: 'other'),
            ),
          ),
        );
        if (!updateSent.isCompleted) updateSent.complete();
        await responseGate.future;
        return {'stopReason': 'end_turn'};
      });

      final channel = PairByteChannel(agent.clientTransport);
      final seat = await _attach(channel);
      final signals = <SeatSignal>[];
      final sub = seat.signals.listen(signals.add);
      addTearDown(() async {
        await sub.cancel();
        await seat.close();
        await agent.close();
      });
      final acknowledged = _next<PromptAcknowledgedSignal>(seat);
      final started = _next<TurnStartedSignal>(seat);
      final completed = _next<TurnCompletedSignal>(seat);

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'hello'));
      await updateSent.future.timeout(_testTimeout);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(signals.whereType<PromptAcknowledgedSignal>(), isEmpty);
      expect(signals.whereType<TurnStartedSignal>(), isEmpty);

      responseGate.complete(
        const acpd.PromptResponse(stopReason: acpd.StopReason.endTurn),
      );
      await completed.timeout(_testTimeout);
      expect((await acknowledged.timeout(_testTimeout)).deliveryId, 'd1');
      expect((await started.timeout(_testTimeout)).deliveryId, 'd1');
    },
  );

  test(
    'turn with no session update starts immediately before completion',
    () async {
      final agent = MockAgent();
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        return {'stopReason': 'end_turn'};
      });

      final channel = PairByteChannel(agent.clientTransport);
      final seat = await _attach(channel);
      final signals = <SeatSignal>[];
      final sub = seat.signals.listen(signals.add);
      addTearDown(() async {
        await sub.cancel();
        await seat.close();
        await agent.close();
      });

      final result = await seat.submit(
        const SeatSubmission(deliveryId: 'd1', text: 'hello'),
      );
      await _next<TurnCompletedSignal>(seat).timeout(_testTimeout);

      expect(result.status, SeatSubmissionStatus.submitted);
      expect(signals.whereType<PromptAcknowledgedSignal>(), hasLength(1));
      expect(signals.whereType<TurnStartedSignal>(), hasLength(1));
      expect(signals.whereType<TurnCompletedSignal>(), hasLength(1));
      expect(
        signals.indexWhere((signal) => signal is PromptAcknowledgedSignal),
        lessThan(signals.indexWhere((signal) => signal is TurnStartedSignal)),
      );
      expect(
        signals.indexWhere((signal) => signal is TurnStartedSignal),
        lessThan(signals.indexWhere((signal) => signal is TurnCompletedSignal)),
      );
    },
  );

  test('cancel before any update starts then cancels the turn', () async {
    final agent = MockAgent();
    final responseGate = Completer<acpd.PromptResponse>();
    final promptReceived = Completer<void>();
    final cancels = <Object?>[];
    _registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      if (!promptReceived.isCompleted) promptReceived.complete();
      await responseGate.future;
      return {'stopReason': 'end_turn'};
    });
    agent.connection.onNotification('session/cancel', (params) async {
      cancels.add(params);
    });

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await _attach(channel);
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    addTearDown(() async {
      await sub.cancel();
      await seat.close();
      await agent.close();
    });
    final acknowledged = _next<PromptAcknowledgedSignal>(seat);
    final started = _next<TurnStartedSignal>(seat);
    final cancelled = _next<TurnCancelledSignal>(seat);

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'long'));
    await promptReceived.future.timeout(_testTimeout);
    await seat.cancel(const SeatCancelRequest(deliveryId: 'd1'));

    await acknowledged.timeout(_testTimeout);
    await started.timeout(_testTimeout);
    expect((await cancelled.timeout(_testTimeout)).deliveryId, 'd1');
    expect(cancels, hasLength(1));
    expect(
      signals.indexWhere((signal) => signal is PromptAcknowledgedSignal),
      lessThan(signals.indexWhere((signal) => signal is TurnStartedSignal)),
    );
    expect(
      signals.indexWhere((signal) => signal is TurnStartedSignal),
      lessThan(signals.indexWhere((signal) => signal is TurnCancelledSignal)),
    );

    responseGate.complete(
      const acpd.PromptResponse(stopReason: acpd.StopReason.endTurn),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(signals.whereType<TurnCancelledSignal>(), hasLength(1));
    expect(signals.whereType<TurnCompletedSignal>(), isEmpty);
  });

  test('prompt uses promptTimeout instead of the handshake timeout', () async {
    final agent = MockAgent();
    _registerHandshake(agent);
    agent.connection.onRequest(
      'session/prompt',
      (params) => Completer<Object?>().future,
    );

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await _attach(
      channel,
      config: const AcpProtocolConfig(
        sessionCwd: '/work',
        requestTimeout: Duration(seconds: 2),
        promptTimeout: Duration(milliseconds: 20),
      ),
    );
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    addTearDown(() async {
      await sub.cancel();
      await seat.close();
      await agent.close();
    });
    final failed = _next<TurnFailedSignal>(seat);

    final result = await seat.submit(
      const SeatSubmission(deliveryId: 'd1', text: 'long'),
    );
    final signal = await failed.timeout(const Duration(seconds: 1));

    expect(result.status, SeatSubmissionStatus.submitted);
    expect(signal.deliveryId, 'd1');
    expect(signal.message, contains('Request "session/prompt" timed out'));
    expect(signals.whereType<PromptAcknowledgedSignal>(), hasLength(1));
    expect(signals.whereType<TurnStartedSignal>(), hasLength(1));
  });

  test(
    'auth-required prompt error emits auth required and failed turn',
    () async {
      final agent = MockAgent();
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        throw acpd.RpcError.fromCode(acpd.ErrorCode.authRequired);
      });

      final channel = PairByteChannel(agent.clientTransport);
      final seat = await _attach(channel);
      final signals = <SeatSignal>[];
      final sub = seat.signals.listen(signals.add);
      addTearDown(() async {
        await sub.cancel();
        await seat.close();
        await agent.close();
      });

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'hi'));
      await _next<TurnFailedSignal>(seat).timeout(_testTimeout);

      expect(signals.whereType<AuthRequiredSignal>(), hasLength(1));
      expect(
        signals.whereType<TurnFailedSignal>().single.message,
        contains('Authentication required'),
      );
      expect(signals.whereType<PromptAcknowledgedSignal>(), hasLength(1));
      expect(signals.whereType<TurnStartedSignal>(), hasLength(1));
    },
  );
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

Future<T> _next<T extends SeatSignal>(SeatChannel seat) {
  final future = seat.signals
      .firstWhere((signal) => signal is T)
      .then((signal) => signal as T);
  unawaited(future.then<void>((_) {}, onError: (Object _, StackTrace __) {}));
  return future;
}

Future<SeatChannel> _attach(
  ByteChannel channel, {
  AcpProtocolConfig config = const AcpProtocolConfig(sessionCwd: '/work'),
}) => AcpProtocolDriver(config).attach(
  channel,
  const ProtocolSessionContext(
    protocol: AgentProtocol.acp,
    launchPlanDigest: 'digest',
    securityPolicy: LaunchSecurityPolicy.ask,
  ),
);
