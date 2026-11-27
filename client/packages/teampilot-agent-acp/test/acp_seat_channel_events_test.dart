import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:acpd_test/acpd_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

import 'support/pair_byte_channel.dart';

void main() {
  test(
    'channel emits text, merged tool and usage content with control signals',
    () async {
      final agent = MockAgent();
      final responseGate = Completer<acpd.PromptResponse>();
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        final context = acpd.AgentContext(agent.connection);
        context.sessionUpdate(
          sessionId: 'acp-1',
          update: acpd.AgentMessageChunk(
            chunk: _chunk(const acpd.TextContentBlock(text: 'working')),
          ),
        );
        context.sessionUpdate(
          sessionId: 'acp-1',
          update: acpd.ToolCallUpdateSession(
            toolCall: acpd.ToolCall(
              toolCallId: 'tool-1',
              title: 'Run',
              kind: acpd.ToolKind.execute,
              status: acpd.ToolCallStatus.pending,
              rawInput: const {'command': 'dart test'},
            ),
          ),
        );
        context.sessionUpdate(
          sessionId: 'acp-1',
          update: acpd.ToolCallStatusUpdate(
            update: const acpd.ToolCallUpdate(
              toolCallId: 'tool-1',
              title: 'Run tests',
              status: acpd.ToolCallStatus.inProgress,
              content: [],
            ),
          ),
        );
        context.sessionUpdate(
          sessionId: 'acp-1',
          update: acpd.ToolCallStatusUpdate(
            update: const acpd.ToolCallUpdate(
              toolCallId: 'tool-1',
              status: acpd.ToolCallStatus.completed,
              rawOutput: 'All tests passed',
            ),
          ),
        );
        context.sessionUpdate(
          sessionId: 'acp-1',
          update: acpd.UsageSessionUpdate(
            used: 42,
            cost: const acpd.Cost(amount: 0.5, currency: 'USD'),
          ),
        );
        await responseGate.future;
        return {'stopReason': 'end_turn'};
      });

      final seat = await _attach(agent);
      final signals = <SeatSignal>[];
      final signalSub = seat.signals.listen(signals.add);
      addTearDown(signalSub.cancel);
      final events = <SeatContentEvent>[];
      final enoughEvents = Completer<void>();
      final eventSub = seat.events.listen((event) {
        events.add(event);
        if (events.length == 5 && !enoughEvents.isCompleted) {
          enoughEvents.complete();
        }
      });
      addTearDown(eventSub.cancel);

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      await enoughEvents.future.timeout(_testTimeout);

      expect(events.map((event) => event.payload), [
        const TextDelta('working'),
        isA<ToolStarted>(),
        isA<ToolUpdated>(),
        isA<ToolCompleted>(),
        isA<UsageUpdated>(),
      ]);
      expect(events.map((event) => event.sourceCursor?.value), [
        'acp-1',
        'acp-2',
        'acp-3',
        'acp-4',
        'acp-5',
      ]);
      expect(events.every((event) => event.nativeEventId == null), isTrue);
      final started = (events[1].payload as ToolStarted).tool;
      expect(started.name, 'execute');
      expect(started.inputText, '{"command":"dart test"}');
      expect(
        (events[2].payload as ToolUpdated).tool,
        const ToolCallSnapshot(
          id: 'tool-1',
          name: 'execute',
          title: 'Run tests',
          status: ToolCallStatus.running,
          inputText: '{"command":"dart test"}',
          outputText: '',
        ),
      );
      expect((events[3].payload as ToolCompleted).result, 'All tests passed');
      expect(
        (events[4].payload as UsageUpdated).usage,
        UsageSnapshot(totalTokens: 42, cost: 0.5, currency: 'USD'),
      );
      expect(signals.whereType<PromptAcknowledgedSignal>(), hasLength(1));
      expect(signals.whereType<TurnStartedSignal>(), hasLength(1));

      responseGate.complete(
        const acpd.PromptResponse(stopReason: acpd.StopReason.endTurn),
      );
      await seat.signals
          .firstWhere((signal) => signal is TurnCompletedSignal)
          .timeout(_testTimeout);
      expect(signals.whereType<PromptAcknowledgedSignal>(), hasLength(1));
      expect(signals.whereType<TurnStartedSignal>(), hasLength(1));
    },
  );

  test(
    'duplicate native ids are preserved and fallback cursors stay monotonic',
    () async {
      final agent = MockAgent();
      final responseGate = Completer<acpd.PromptResponse>();
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        final context = acpd.AgentContext(agent.connection);
        context.sessionUpdate(
          sessionId: 'acp-1',
          update: acpd.AgentMessageChunk(
            chunk: _chunk(const acpd.TextContentBlock(text: 'first')),
          ),
        );
        final duplicate = acpd.AgentMessageChunk(
          chunk: _chunk(
            const acpd.TextContentBlock(text: 'duplicate'),
            meta: const {'nativeEventId': 'native-1'},
          ),
        );
        context.sessionUpdate(sessionId: 'acp-1', update: duplicate);
        context.sessionUpdate(sessionId: 'acp-1', update: duplicate);
        context.sessionUpdate(
          sessionId: 'acp-1',
          update: acpd.CurrentModeSessionUpdate(currentModeId: 'code'),
        );
        context.sessionUpdate(
          sessionId: 'acp-1',
          update: acpd.AgentMessageChunk(
            chunk: _chunk(const acpd.TextContentBlock(text: 'last')),
          ),
        );
        await responseGate.future;
        return {'stopReason': 'end_turn'};
      });

      final seat = await _attach(agent);
      final events = <SeatContentEvent>[];
      final enoughEvents = Completer<void>();
      final sub = seat.events.listen((event) {
        events.add(event);
        if (events.length == 4 && !enoughEvents.isCompleted) {
          enoughEvents.complete();
        }
      });
      addTearDown(sub.cancel);

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      await enoughEvents.future.timeout(_testTimeout);

      expect(events.map((event) => event.nativeEventId), [
        null,
        'native-1',
        'native-1',
        null,
      ]);
      expect(events.map((event) => event.sourceCursor?.value), [
        'acp-1',
        'native-1',
        'native-1',
        'acp-2',
      ]);
      expect(events[1].payload, events[2].payload);

      responseGate.complete(
        const acpd.PromptResponse(stopReason: acpd.StopReason.endTurn),
      );
    },
  );

  test(
    'replayed tool update cannot regress the channel merge baseline',
    () async {
      final agent = MockAgent();
      final responseGate = Completer<acpd.PromptResponse>();
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        final context = acpd.AgentContext(agent.connection);
        final started = acpd.ToolCallUpdateSession(
          toolCall: acpd.ToolCall(
            toolCallId: 'tool-1',
            title: 'Run',
            kind: acpd.ToolKind.execute,
            status: acpd.ToolCallStatus.pending,
            rawInput: 'dart test',
            meta: const {'nativeEventId': 'tool-start'},
          ),
        );
        context.sessionUpdate(sessionId: 'acp-1', update: started);
        context.sessionUpdate(
          sessionId: 'acp-1',
          update: acpd.ToolCallStatusUpdate(
            update: const acpd.ToolCallUpdate(
              toolCallId: 'tool-1',
              status: acpd.ToolCallStatus.inProgress,
              meta: {'nativeEventId': 'tool-running'},
            ),
          ),
        );
        context.sessionUpdate(sessionId: 'acp-1', update: started);
        context.sessionUpdate(
          sessionId: 'acp-1',
          update: acpd.ToolCallStatusUpdate(
            update: const acpd.ToolCallUpdate(
              toolCallId: 'tool-1',
              title: 'Renamed',
              meta: {'nativeEventId': 'tool-title'},
            ),
          ),
        );
        await responseGate.future;
        return {'stopReason': 'end_turn'};
      });

      final seat = await _attach(agent);
      final events = <SeatContentEvent>[];
      final enoughEvents = Completer<void>();
      final sub = seat.events.listen((event) {
        events.add(event);
        if (events.length == 4 && !enoughEvents.isCompleted) {
          enoughEvents.complete();
        }
      });
      addTearDown(sub.cancel);

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      await enoughEvents.future.timeout(_testTimeout);

      expect(events[2].payload, events[0].payload);
      expect(
        (events[3].payload as ToolUpdated).tool,
        const ToolCallSnapshot(
          id: 'tool-1',
          name: 'execute',
          title: 'Renamed',
          status: ToolCallStatus.running,
          inputText: 'dart test',
        ),
      );

      responseGate.complete(
        const acpd.PromptResponse(stopReason: acpd.StopReason.endTurn),
      );
    },
  );

  test('events emitted before listen are flushed in order', () async {
    final agent = MockAgent();
    _registerHandshake(agent);
    final seat = await _attach(agent);
    seat.handleSessionUpdate(
      _notification(
        acpd.AgentMessageChunk(
          chunk: _chunk(const acpd.TextContentBlock(text: 'pending')),
        ),
      ),
    );
    seat.handleSessionUpdate(_notification(acpd.UsageSessionUpdate(used: 7)));
    final events = <SeatContentEvent>[];
    final enoughEvents = Completer<void>();
    final sub = seat.events.listen((event) {
      events.add(event);
      if (events.length == 2 && !enoughEvents.isCompleted) {
        enoughEvents.complete();
      }
    });
    addTearDown(sub.cancel);
    await enoughEvents.future.timeout(_testTimeout);

    expect(events.map((event) => event.payload), [
      const TextDelta('pending'),
      isA<UsageUpdated>(),
    ]);
    expect(events.map((event) => event.sourceCursor?.value), [
      'acp-1',
      'acp-2',
    ]);
  });

  test(
    'content arriving after cancel is fenced until the next prompt',
    () async {
      final agent = MockAgent();
      final responseGate = Completer<acpd.PromptResponse>();
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        acpd.AgentContext(agent.connection).sessionUpdate(
          sessionId: 'acp-1',
          update: acpd.AgentMessageChunk(
            chunk: _chunk(const acpd.TextContentBlock(text: 'before cancel')),
          ),
        );
        await responseGate.future;
        return {'stopReason': 'end_turn'};
      });

      final seat = await _attach(agent);
      final events = <SeatContentEvent>[];
      final sub = seat.events.listen(events.add);
      addTearDown(sub.cancel);
      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      await _waitFor(() => events.isNotEmpty);

      await seat.cancel(const SeatCancelRequest(deliveryId: 'd1'));
      seat.handleSessionUpdate(
        _notification(
          acpd.AgentMessageChunk(
            chunk: _chunk(const acpd.TextContentBlock(text: 'late')),
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(events.map((event) => event.payload), [
        const TextDelta('before cancel'),
      ]);
    },
  );

  test('a stale cancel cannot fence the active prompt', () async {
    final agent = MockAgent();
    final responseGate = Completer<acpd.PromptResponse>();
    _registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      acpd.AgentContext(agent.connection).sessionUpdate(
        sessionId: 'acp-1',
        update: acpd.AgentMessageChunk(
          chunk: _chunk(const acpd.TextContentBlock(text: 'before cancel')),
        ),
      );
      await responseGate.future;
      return {'stopReason': 'end_turn'};
    });

    final seat = await _attach(agent);
    final events = <SeatContentEvent>[];
    final sub = seat.events.listen(events.add);
    addTearDown(sub.cancel);
    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
    await _waitFor(() => events.isNotEmpty);

    await seat.cancel(const SeatCancelRequest(deliveryId: 'stale'));
    seat.handleSessionUpdate(
      _notification(
        acpd.AgentMessageChunk(
          chunk: _chunk(const acpd.TextContentBlock(text: 'still active')),
        ),
      ),
    );
    await _waitFor(() => events.length == 2);

    expect(events.map((event) => event.payload), [
      const TextDelta('before cancel'),
      const TextDelta('still active'),
    ]);
    responseGate.complete(
      const acpd.PromptResponse(stopReason: acpd.StopReason.endTurn),
    );
  });

  test('native stop reasons remain attached to completion signals', () async {
    final cases = <acpd.StopReason, String>{
      acpd.StopReason.endTurn: 'end_turn',
      acpd.StopReason.maxTokens: 'max_tokens',
      acpd.StopReason.refusal: 'refusal',
    };
    for (final entry in cases.entries) {
      final agent = MockAgent();
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        return {'stopReason': entry.key.toJson()};
      });
      final seat = await _attach(agent);
      final completed = seat.signals.firstWhere(
        (signal) => signal is TurnCompletedSignal,
      );
      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      expect(
        ((await completed.timeout(_testTimeout)) as TurnCompletedSignal)
            .stopReason,
        entry.value,
      );
      await seat.close();
      await agent.close();
    }
  });

  test(
    'client notification requests publish decoded content and exact ack',
    () async {
      final agent = MockAgent();
      _registerHandshake(agent);
      final seat = await _attach(
        agent,
        config: const AcpProtocolConfig(
          sessionCwd: '/work',
          notificationClientMethods: ['cursor/update_todos'],
          decodeClientNotification: _decodeNotification,
          encodeClientNotificationAck: _encodeNotificationAck,
        ),
      );
      final event = seat.events.first;
      final ack = seat.handleClientNotificationRequest('cursor/update_todos', {
        'todos': [
          {'id': '1', 'content': 'Ship', 'status': 'pending'},
        ],
        'merge': true,
      });
      expect(
        (await event.timeout(_testTimeout)).payload,
        const ClientNotification(
          method: 'cursor/update_todos',
          params: {
            'todos': [
              {'id': '1', 'content': 'Ship', 'status': 'pending'},
            ],
            'merge': true,
          },
        ),
      );
      expect(ack, {
        'outcome': {
          'outcome': 'accepted',
          'todos': [
            {'id': '1', 'content': 'Ship', 'status': 'pending'},
          ],
        },
      });
    },
  );

  test(
    'cancel fences client notification content until the next prompt',
    () async {
      final agent = MockAgent();
      final responseGate = Completer<acpd.PromptResponse>();
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        await responseGate.future;
        return {'stopReason': 'end_turn'};
      });
      final seat = await _attach(
        agent,
        config: const AcpProtocolConfig(
          sessionCwd: '/work',
          decodeClientNotification: _decodeNotification,
        ),
      );
      final events = <SeatContentEvent>[];
      final sub = seat.events.listen(events.add);
      addTearDown(sub.cancel);
      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      await seat.cancel(const SeatCancelRequest(deliveryId: 'd1'));
      seat.handleClientNotification('cursor/update_todos', const {});
      await Future<void>.delayed(Duration.zero);
      expect(events, isEmpty);
      responseGate.complete(
        const acpd.PromptResponse(stopReason: acpd.StopReason.endTurn),
      );
    },
  );

  test('close closes both streams and ignores later updates', () async {
    final agent = MockAgent();
    _registerHandshake(agent);
    final seat = await _attach(agent);
    final signalsDone = Completer<void>();
    final eventsDone = Completer<void>();
    final signalSub = seat.signals.listen((_) {}, onDone: signalsDone.complete);
    final eventSub = seat.events.listen((_) {}, onDone: eventsDone.complete);
    addTearDown(signalSub.cancel);
    addTearDown(eventSub.cancel);

    await seat.close();
    await signalsDone.future.timeout(_testTimeout);
    await eventsDone.future.timeout(_testTimeout);
    seat.handleSessionUpdate(
      _notification(
        acpd.AgentMessageChunk(
          chunk: _chunk(const acpd.TextContentBlock(text: 'late')),
        ),
      ),
    );
    await seat.close();
  });

  test('close does not wait for paused stream subscribers', () async {
    final agent = MockAgent();
    _registerHandshake(agent);
    final seat = await _attach(agent);
    final signalsDone = Completer<void>();
    final eventsDone = Completer<void>();
    final signalSub = seat.signals.listen((_) {}, onDone: signalsDone.complete)
      ..pause();
    final eventSub = seat.events.listen((_) {}, onDone: eventsDone.complete)
      ..pause();
    addTearDown(signalSub.cancel);
    addTearDown(eventSub.cancel);

    await seat.close().timeout(_testTimeout);
    expect(signalsDone.isCompleted, isFalse);
    expect(eventsDone.isCompleted, isFalse);

    signalSub.resume();
    eventSub.resume();
    await signalsDone.future.timeout(_testTimeout);
    await eventsDone.future.timeout(_testTimeout);
  });

  test(
    'permission remains a SeatSignal without duplicate typed content',
    () async {
      final agent = MockAgent();
      final responseGate = Completer<acpd.PromptResponse>();
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        await acpd.AgentContext(agent.connection).requestPermission(
          acpd.RequestPermissionRequest(
            sessionId: 'acp-1',
            toolCall: const acpd.ToolCallUpdate(
              toolCallId: 'call-1',
              title: 'Write file',
            ),
            options: const [
              acpd.PermissionOption(
                optionId: 'allow-once',
                name: 'Allow once',
                kind: acpd.PermissionOptionKind.allowOnce,
              ),
            ],
          ),
        );
        await responseGate.future;
        return {'stopReason': 'end_turn'};
      });

      final seat = await _attach(agent);
      final events = <SeatContentEvent>[];
      final eventSub = seat.events.listen(events.add);
      addTearDown(eventSub.cancel);
      final requested = seat.signals.firstWhere(
        (signal) => signal is InteractionRequestedSignal,
      );

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      final signal = await requested.timeout(_testTimeout);

      expect(signal, isA<InteractionRequestedSignal>());
      expect(
        (signal as InteractionRequestedSignal).interaction.kind,
        SeatInteractionKind.permission,
      );
      expect(events, isEmpty);

      responseGate.complete(
        const acpd.PromptResponse(stopReason: acpd.StopReason.endTurn),
      );
    },
  );

  test(
    'auth failure remains a SeatSignal without typed auth content',
    () async {
      final agent = MockAgent();
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        throw acpd.RpcError.fromCode(acpd.ErrorCode.authRequired);
      });

      final seat = await _attach(agent);
      final events = <SeatContentEvent>[];
      final eventSub = seat.events.listen(events.add);
      addTearDown(eventSub.cancel);
      final failed = seat.signals.firstWhere(
        (signal) => signal is TurnFailedSignal,
      );

      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
      await failed.timeout(_testTimeout);

      expect(events, isEmpty);
    },
  );
  test('user message chunks remain user content', () async {
    final agent = MockAgent();
    _registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      acpd.AgentContext(agent.connection).sessionUpdate(
        sessionId: 'acp-1',
        update: acpd.UserMessageChunk(
          chunk: _chunk(const acpd.TextContentBlock(text: 'restored prompt')),
        ),
      );
      return {'stopReason': 'end_turn'};
    });

    final seat = await _attach(agent);
    final event = seat.events.first;
    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));

    expect(
      (await event.timeout(_testTimeout)).payload,
      const UserTextDelta('restored prompt'),
    );
  });

  test(
    'stop metadata translation turns a nominal completion into failure',
    () async {
      final agent = MockAgent();
      _registerHandshake(agent);
      agent.connection.onRequest('session/prompt', (params) async {
        return {
          'stopReason': 'refusal',
          '_meta': {'agent/error': 'Sign in to continue'},
        };
      });

      final seat = await _attach(
        agent,
        config: const AcpProtocolConfig(
          sessionCwd: '/work',
          translateStopMeta: _translateStopMeta,
        ),
      );
      final failed = seat.signals.firstWhere(
        (signal) => signal is TurnFailedSignal,
      );
      await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));

      expect(
        ((await failed.timeout(_testTimeout)) as TurnFailedSignal).message,
        'Sign in to continue',
      );
    },
  );

  test('translated auth failures emit AuthRequiredSignal once', () async {
    final agent = MockAgent();
    _registerHandshake(agent);
    agent.connection.onRequest('session/prompt', (params) async {
      return {
        'stopReason': 'refusal',
        '_meta': {'agent/error': 'Sign in to continue'},
      };
    });

    final seat = await _attach(
      agent,
      config: const AcpProtocolConfig(
        sessionCwd: '/work',
        translateStopMeta: _translateStopMeta,
        isAuthRequiredStop: _isAuthRequiredStop,
      ),
    );
    final signals = <SeatSignal>[];
    final signalSub = seat.signals.listen(signals.add);
    addTearDown(signalSub.cancel);

    await seat.submit(const SeatSubmission(deliveryId: 'd1', text: 'go'));
    await seat.signals
        .firstWhere((signal) => signal is TurnFailedSignal)
        .timeout(_testTimeout);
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
      _registerHandshake(agent);
      final seat = await _attach(
        agent,
        config: const AcpProtocolConfig(
          sessionCwd: '/work',
          translateOutOfTurnRunEnd: _translateOutOfTurn,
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
        (await event.timeout(_testTimeout)).payload,
        const OutOfTurnRunEnded(reason: 'end_turn'),
      );
    },
  );

  test(
    'cancel waits briefly before abandoning an unresponsive prompt',
    () async {
      final agent = MockAgent();
      _registerHandshake(agent);
      agent.connection.onRequest(
        'session/prompt',
        (params) => Completer<Object?>().future,
      );
      final seat = await _attach(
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
      await cancelled.timeout(_testTimeout);

      expect(
        stopwatch.elapsed,
        greaterThanOrEqualTo(const Duration(milliseconds: 25)),
      );
    },
  );
}

List<SeatContentEvent> _decodeNotification(
  String method,
  Map<String, Object?> params,
) => [
  SeatContentEvent(
    payload: ClientNotification(method: method, params: params),
  ),
];

Map<String, Object?> _encodeNotificationAck(
  String method,
  Map<String, Object?> params,
) => {
  'outcome': {'outcome': 'accepted', 'todos': params['todos']},
};

String? _translateStopMeta(String reason, Map<String, Object?> meta) =>
    reason == 'refusal' ? meta['agent/error'] as String? : null;

bool _isAuthRequiredStop(String message) => message == 'Sign in to continue';

String? _translateOutOfTurn(Map<String, Object?> update) =>
    update['sessionUpdate'] == 'session_end' ? 'end_turn' : null;

const _testTimeout = Duration(seconds: 2);

Future<void> _waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(_testTimeout);
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(condition(), isTrue);
}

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

Future<AcpSeatChannel> _attach(
  MockAgent agent, {
  AcpProtocolConfig config = const AcpProtocolConfig(sessionCwd: '/work'),
}) async {
  final seat =
      await AcpProtocolDriver(config).attach(
            PairByteChannel(agent.clientTransport),
            const ProtocolSessionContext(
              protocol: AgentProtocol.acp,
              launchPlanDigest: 'digest',
              securityPolicy: LaunchSecurityPolicy.ask,
            ),
          )
          as AcpSeatChannel;
  addTearDown(() async {
    await seat.close();
    await agent.close();
  });
  return seat;
}

acpd.SessionUpdateNotification _notification(acpd.SessionUpdate update) =>
    acpd.SessionUpdateNotification(sessionId: 'acp-1', update: update);

acpd.ContentChunk _chunk(
  acpd.ContentBlock content, {
  Map<String, Object?> meta = const {},
}) => acpd.ContentChunk(content: content, meta: meta);
