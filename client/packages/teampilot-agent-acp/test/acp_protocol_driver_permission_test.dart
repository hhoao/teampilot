import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/pair_byte_channel.dart';
import 'support/permission_wire.dart';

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

  test(
    'policy changes affect subsequent permissions, not held requests',
    () async {
      final agent = MockAgent();
      final seen = <acpd.RequestPermissionOutcome>[];
      _registerAgent(agent, seen);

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

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      await requested.timeout(_testTimeout);
      seat.setPermissionPolicy(LaunchSecurityPolicy.fullAccess);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(seen, isEmpty);

      await seat.respond(
        const SeatInteractionResponse(
          interactionId: 'call-1',
          payload: {'optionId': 'allow-once'},
        ),
      );
      expect(
        (await _waitForOutcome(seen) as acpd.PermissionSelected).optionId,
        'allow-once',
      );

      await seat.submit(const SeatSubmission(deliveryId: 'd2', text: 'again'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(seen, hasLength(2));
      expect(seen.last, isA<acpd.PermissionSelected>());
      expect((seen.last as acpd.PermissionSelected).optionId, 'allow-once');
      expect(signals.whereType<InteractionRequestedSignal>(), hasLength(1));
    },
  );

  test('cancel resolves a pending permission and unblocks the agent', () async {
    final agent = MockAgent();
    final permissionOutcome = Completer<acpd.RequestPermissionOutcome>();
    final cancels = <Object?>[];
    _registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      final outcome = await requestPermissionOverWire(
        agent.connection,
        _permissionRequest(),
      );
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
        requestPermissionOverWire(
          agent.connection,
          _permissionRequest(),
        ).then<void>(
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
          requestPermissionOverWire(
            agent.connection,
            _permissionRequest(),
          ).then<void>((_) {}, onError: (Object _, StackTrace __) {}),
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

  test('held permission times out cancelled and is removed cleanly', () async {
    final agent = MockAgent();
    final seen = <acpd.RequestPermissionOutcome>[];
    _registerAgent(agent, seen);

    final channel = PairByteChannel(agent.clientTransport);
    final seat = await _attach(
      channel,
      LaunchSecurityPolicy.ask,
      config: const AcpProtocolConfig(
        sessionCwd: '/work',
        permissionTimeout: Duration(milliseconds: 20),
      ),
    );
    final signals = <SeatSignal>[];
    final sub = seat.signals.listen(signals.add);
    addTearDown(() async {
      await sub.cancel();
      await seat.close();
      await agent.close();
    });

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
    final outcome = await _waitForOutcome(seen);
    expect(outcome, isA<acpd.PermissionCancelled>());
    final resolved = signals.whereType<InteractionResolvedSignal>().single;
    expect(resolved.response?.payload, {'cancelled': true});

    await seat.respond(
      const SeatInteractionResponse(
        interactionId: 'call-1',
        payload: {'optionId': 'allow-once'},
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(signals.whereType<InteractionResolvedSignal>(), hasLength(1));
  });

  test(
    'ask auto-allows teammate-bus permission during session setup',
    () async {
      final agent = MockAgent();
      final seen = <acpd.RequestPermissionOutcome>[];
      _registerHandshake(agent);
      agent.connection.onRequest('session/new', (params) async {
        seen.add(
          await requestPermissionOverWire(
            agent.connection,
            acpd.RequestPermissionRequest(
              sessionId: 'acp-1',
              toolCall: const acpd.ToolCallUpdate(
                toolCallId: 'setup-bus',
                title: 'teammate-bus-send_message: send_message',
              ),
              options: [
                acpd.PermissionOption(
                  optionId: 'setup-allow-id',
                  name: 'Allow',
                  kind: acpd.PermissionOptionKind.allowOnce,
                ),
              ],
            ),
          ),
        );
        return {'sessionId': 'acp-1'};
      });

      final seat = await _attach(
        PairByteChannel(agent.clientTransport),
        LaunchSecurityPolicy.ask,
      );
      final signals = <SeatSignal>[];
      final sub = seat.signals.listen(signals.add);
      addTearDown(() async {
        await sub.cancel();
        await seat.close();
        await agent.close();
      });

      expect(
        (await _waitForOutcome(seen) as acpd.PermissionSelected).optionId,
        'setup-allow-id',
      );
      expect(signals.whereType<InteractionRequestedSignal>(), isEmpty);
    },
  );

  test(
    'ask auto-allows teammate-bus detected in nested raw metadata',
    () async {
      final agent = MockAgent();
      final seen = <acpd.RequestPermissionOutcome>[];
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        seen.add(
          await requestPermissionOverWire(
            agent.connection,
            acpd.RequestPermissionRequest(
              sessionId: 'acp-1',
              toolCall: acpd.ToolCallUpdate(
                toolCallId: 'bus-1',
                title: 'read_messages',
                rawInput: const {'channel': 'general'},
                meta: const {
                  'mcp': {'server': 'teammate-bus'},
                },
              ),
              options: const [
                acpd.PermissionOption(
                  optionId: 'Exact.Allow-Once-ID',
                  name: 'Allow once',
                  kind: acpd.PermissionOptionKind.allowOnce,
                ),
                acpd.PermissionOption(
                  optionId: 'reject-once',
                  name: 'Reject',
                  kind: acpd.PermissionOptionKind.rejectOnce,
                ),
              ],
            ),
          ),
        );
        return {'stopReason': 'end_turn'};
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

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      final outcome = await _waitForOutcome(seen);
      expect(outcome, isA<acpd.PermissionSelected>());
      expect(
        (outcome as acpd.PermissionSelected).optionId,
        'Exact.Allow-Once-ID',
      );
      expect(signals.whereType<InteractionRequestedSignal>(), isEmpty);
    },
  );

  test(
    'full access prefers grantable allowAlways with exact option id',
    () async {
      final agent = MockAgent();
      final seen = <acpd.RequestPermissionOutcome>[];
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        seen.add(
          await requestPermissionOverWire(
            agent.connection,
            acpd.RequestPermissionRequest(
              sessionId: 'acp-1',
              toolCall: const acpd.ToolCallUpdate(
                toolCallId: 'call-1',
                title: 'write file',
              ),
              options: const [
                acpd.PermissionOption(
                  optionId: 'once-id',
                  name: 'Allow once',
                  kind: acpd.PermissionOptionKind.allowOnce,
                ),
                acpd.PermissionOption(
                  optionId: 'Always.Exact-ID',
                  name: 'Always allow',
                  kind: acpd.PermissionOptionKind.allowAlways,
                ),
              ],
            ),
          ),
        );
        return {'stopReason': 'end_turn'};
      });

      final channel = PairByteChannel(agent.clientTransport);
      final seat = await _attach(channel, LaunchSecurityPolicy.fullAccess);
      final signals = <SeatSignal>[];
      final sub = seat.signals.listen(signals.add);
      addTearDown(() async {
        await sub.cancel();
        await seat.close();
        await agent.close();
      });

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      final outcome = await _waitForOutcome(seen);
      expect((outcome as acpd.PermissionSelected).optionId, 'Always.Exact-ID');
      expect(signals.whereType<InteractionRequestedSignal>(), isEmpty);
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
  test('Cursor blocking client request is held and answered exactly', () async {
    final agent = MockAgent();
    final outcome = Completer<Object?>();
    _registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      outcome.complete(
        await agent.connection.sendRequest<Object?>(
          'cursor/ask_question',
          params: const {
            'toolCallId': 'ask-1',
            'questions': [
              {
                'id': 'q1',
                'question': 'Continue?',
                'options': [
                  {'id': 'yes', 'label': 'Yes'},
                ],
              },
            ],
          },
          mapResult: (result) => result,
        ),
      );
      return {'stopReason': 'end_turn'};
    });
    final seat = await _attach(
      PairByteChannel(agent.clientTransport),
      LaunchSecurityPolicy.ask,
      config: const AcpProtocolConfig(
        sessionCwd: '/work',
        blockingClientMethods: ['cursor/ask_question'],
        decodeClientRequest: _decodeClientRequest,
        encodeClientRequestResponse: _encodeClientRequestResponse,
      ),
    );
    final requested = seat.signals.firstWhere(
      (signal) => signal is InteractionRequestedSignal,
    );

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
    final interaction =
        ((await requested.timeout(_testTimeout)) as InteractionRequestedSignal)
            .interaction;
    expect(interaction.id, 'ask-1');
    expect(interaction.kind, SeatInteractionKind.question);

    await seat.respond(
      SeatInteractionResponse(
        interactionId: 'ask-1',
        payload: const {
          'answers': [
            {
              'questionId': 'q1',
              'selectedOptionIds': ['yes'],
            },
          ],
        },
      ),
    );

    expect(await outcome.future.timeout(_testTimeout), {
      'outcome': {
        'outcome': 'answered',
        'answers': [
          {
            'questionId': 'q1',
            'selectedOptionIds': ['yes'],
          },
        ],
      },
    });
  });

  test('permission replies nest the ACP outcome on the wire', () async {
    final agent = MockAgent();
    final reply = Completer<Object?>();
    _registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      final raw = await agent.connection.sendRequest<Object?>(
        acpd.RequestPermissionRequest.methodName,
        params: _permissionRequest().toJson(),
        mapResult: (result) => result,
        timeout: _testTimeout,
      );
      if (!reply.isCompleted) reply.complete(raw);
      return {'stopReason': 'end_turn'};
    });

    final seat = await _attach(
      PairByteChannel(agent.clientTransport),
      LaunchSecurityPolicy.ask,
    );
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

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
    await requested.timeout(_testTimeout);
    await seat.respond(
      const SeatInteractionResponse(
        interactionId: 'call-1',
        payload: {'optionId': 'allow-once'},
      ),
    );

    // Real agents read `response.outcome.outcome`; a flat reply reads as
    // "not selected" and aborts the tool call.
    expect(await reply.future.timeout(_testTimeout), {
      'outcome': {'outcome': 'selected', 'optionId': 'allow-once'},
    });
  });

  test('a rejected permission also nests the cancelled outcome', () async {
    final agent = MockAgent();
    final reply = Completer<Object?>();
    _registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      final raw = await agent.connection.sendRequest<Object?>(
        acpd.RequestPermissionRequest.methodName,
        params: _permissionRequest().toJson(),
        mapResult: (result) => result,
        timeout: _testTimeout,
      );
      if (!reply.isCompleted) reply.complete(raw);
      return {'stopReason': 'cancelled'};
    });

    final seat = await _attach(
      PairByteChannel(agent.clientTransport),
      LaunchSecurityPolicy.ask,
    );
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

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
    await requested.timeout(_testTimeout);
    await seat.respond(
      const SeatInteractionResponse(
        interactionId: 'call-1',
        payload: {'cancelled': true},
      ),
    );

    expect(await reply.future.timeout(_testTimeout), {
      'outcome': {'outcome': 'cancelled'},
    });
  });

  test(
    'full access auto-allows a CodeBuddy Bash request with a nested reply',
    () async {
      final agent = MockAgent();
      final reply = Completer<Object?>();
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        final raw = await agent.connection.sendRequest<Object?>(
          acpd.RequestPermissionRequest.methodName,
          params: _codeBuddyBashPermission().toJson(),
          mapResult: (result) => result,
          timeout: _testTimeout,
        );
        if (!reply.isCompleted) reply.complete(raw);
        return {'stopReason': 'end_turn'};
      });

      final seat = await _attach(
        PairByteChannel(agent.clientTransport),
        LaunchSecurityPolicy.fullAccess,
      );
      final signals = <SeatSignal>[];
      final sub = seat.signals.listen(signals.add);
      addTearDown(() async {
        await sub.cancel();
        await seat.close();
        await agent.close();
      });

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));

      expect(await reply.future.timeout(_testTimeout), {
        'outcome': {'outcome': 'selected', 'optionId': 'allow_always'},
      });
      expect(signals.whereType<InteractionRequestedSignal>(), isEmpty);
    },
  );

  test(
    'permission without a title reuses the announced tool call title',
    () async {
      final agent = MockAgent();
      _registerHandshake(agent);
      final seat = await _attach(
        PairByteChannel(agent.clientTransport),
        LaunchSecurityPolicy.ask,
      );
      final signals = <SeatSignal>[];
      final sub = seat.signals.listen(signals.add);
      addTearDown(() async {
        await sub.cancel();
        await seat.close();
        await agent.close();
      });

      final toolStarted = seat.events.firstWhere(
        (event) => event.payload is ToolStarted,
      );
      agent.connection.notify(
        'session/update',
        params: const {
          'sessionId': 'acp-1',
          'update': {
            'sessionUpdate': 'tool_call',
            'toolCallId': 'call-bash',
            'title': 'Bash: ls -la',
            'kind': 'execute',
            'status': 'pending',
          },
        },
      );
      await toolStarted.timeout(_testTimeout);

      final reply = agent.connection.sendRequest<Object?>(
        acpd.RequestPermissionRequest.methodName,
        params: _codeBuddyBashPermission().toJson(),
        mapResult: (result) => result,
        timeout: _testTimeout,
      );
      final requested =
          await seat.signals
                  .firstWhere((signal) => signal is InteractionRequestedSignal)
                  .timeout(_testTimeout)
              as InteractionRequestedSignal;
      expect(requested.interaction.title, 'Bash: ls -la');

      await seat.respond(
        const SeatInteractionResponse(
          interactionId: 'call-bash',
          payload: {'optionId': 'allow_always'},
        ),
      );
      expect(await reply, {
        'outcome': {'outcome': 'selected', 'optionId': 'allow_always'},
      });
    },
  );

  test(
    'permission without a title or announced tool call summarizes raw input',
    () async {
      final agent = MockAgent();
      _registerHandshake(agent);
      final seat = await _attach(
        PairByteChannel(agent.clientTransport),
        LaunchSecurityPolicy.ask,
      );
      final sub = seat.signals.listen((_) {});
      addTearDown(() async {
        await sub.cancel();
        await seat.close();
        await agent.close();
      });

      final reply = agent.connection.sendRequest<Object?>(
        acpd.RequestPermissionRequest.methodName,
        params: _codeBuddyBashPermission().toJson(),
        mapResult: (result) => result,
        timeout: _testTimeout,
      );
      final requested =
          await seat.signals
                  .firstWhere((signal) => signal is InteractionRequestedSignal)
                  .timeout(_testTimeout)
              as InteractionRequestedSignal;
      expect(requested.interaction.title, 'ls -la');

      await seat.respond(
        const SeatInteractionResponse(
          interactionId: 'call-bash',
          payload: {'optionId': 'allow_always'},
        ),
      );
      expect(await reply, {
        'outcome': {'outcome': 'selected', 'optionId': 'allow_always'},
      });
    },
  );

  test('config.encodePermissionResponse overrides the wire shape', () async {
    final agent = MockAgent();
    final reply = Completer<Object?>();
    _registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      final raw = await agent.connection.sendRequest<Object?>(
        acpd.RequestPermissionRequest.methodName,
        params: _permissionRequest().toJson(),
        mapResult: (result) => result,
        timeout: _testTimeout,
      );
      if (!reply.isCompleted) reply.complete(raw);
      return {'stopReason': 'end_turn'};
    });

    final seat = await _attach(
      PairByteChannel(agent.clientTransport),
      LaunchSecurityPolicy.ask,
      config: const AcpProtocolConfig(
        sessionCwd: '/work',
        encodePermissionResponse: _customPermissionEncoder,
      ),
    );
    final sub = seat.signals.listen((_) {});
    addTearDown(() async {
      await sub.cancel();
      await seat.close();
      await agent.close();
    });
    final requested = seat.signals.firstWhere(
      (signal) => signal is InteractionRequestedSignal,
    );

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
    await requested.timeout(_testTimeout);
    await seat.respond(
      const SeatInteractionResponse(
        interactionId: 'call-1',
        payload: {'optionId': 'allow-once'},
      ),
    );

    expect(await reply.future.timeout(_testTimeout), {
      'custom': {'outcome': 'selected', 'optionId': 'allow-once'},
    });
  });
}

Map<String, Object?> _customPermissionEncoder(
  acpd.RequestPermissionOutcome outcome,
) => {'custom': outcome.toJson()};

SeatInteraction? _decodeClientRequest(
  String method,
  Map<String, Object?> params,
) => method == 'cursor/ask_question'
    ? SeatInteraction(
        id: params['toolCallId'] as String,
        kind: SeatInteractionKind.question,
        title: 'Agent question',
        options: const [],
        payload: params,
      )
    : null;

Map<String, Object?> _encodeClientRequestResponse(
  String method,
  SeatInteraction interaction,
  SeatInteractionResponse response,
) => {
  'outcome': {'outcome': 'answered', 'answers': response.payload['answers']},
};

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
    final outcome = await requestPermissionOverWire(
      agent.connection,
      _permissionRequest(),
    );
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

Future<AcpSeatChannel> _attach(
  ByteChannel channel,
  LaunchSecurityPolicy policy, {
  AcpProtocolConfig config = const AcpProtocolConfig(sessionCwd: '/work'),
}) async =>
    await AcpProtocolDriver(config).attach(
          channel,
          ProtocolSessionContext(
            protocol: AgentProtocol.acp,
            launchPlanDigest: 'digest',
            securityPolicy: policy,
          ),
        )
        as AcpSeatChannel;

Future<acpd.RequestPermissionOutcome> _waitForOutcome(
  List<acpd.RequestPermissionOutcome> seen,
) async {
  final deadline = DateTime.now().add(_testTimeout);
  while (seen.isEmpty && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(seen, hasLength(1));
  return seen.single;
}

/// The option shape CodeBuddy puts on the wire for a Bash approval.
acpd.RequestPermissionRequest _codeBuddyBashPermission() =>
    acpd.RequestPermissionRequest(
      sessionId: 'acp-1',
      toolCall: const acpd.ToolCallUpdate(
        toolCallId: 'call-bash',
        rawInput: {'command': 'ls -la'},
      ),
      options: const [
        acpd.PermissionOption(
          optionId: 'allow_always',
          name: 'Always Allow',
          kind: acpd.PermissionOptionKind.allowAlways,
        ),
        acpd.PermissionOption(
          optionId: 'allow',
          name: 'Allow',
          kind: acpd.PermissionOptionKind.allowOnce,
        ),
        acpd.PermissionOption(
          optionId: 'reject',
          name: 'Reject',
          kind: acpd.PermissionOptionKind.rejectOnce,
        ),
      ],
    );
