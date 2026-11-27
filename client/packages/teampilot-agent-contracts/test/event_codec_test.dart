import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  const codec = AgentEventCodec();
  final occurredAt = DateTime.utc(2026, 11, 26, 10, 30);
  final interaction = SeatInteraction(
    id: 'interaction-1',
    kind: SeatInteractionKind.permission,
    title: 'Run command?',
    options: const [
      SeatInteractionOption(
        id: 'allow',
        label: 'Allow once',
        kind: SeatInteractionOptionKind.allowOnce,
      ),
    ],
    payload: const {
      'command': 'dart test',
      'metadata': {'cwd': '/work'},
    },
  );
  final events = <AgentEvent>[
    const SessionStarted(nativeSessionId: 'native-1'),
    const SessionEnded(reason: 'completed'),
    const TurnStarted(deliveryId: 'delivery-1', nativeRequestId: 'request-1'),
    const TurnCompleted(deliveryId: 'delivery-1', stopReason: 'max_tokens'),
    const ClientNotification(
      method: 'cursor/update_todos',
      params: {
        'todos': [
          {'id': '1', 'content': 'Ship', 'status': 'pending'},
        ],
        'merge': true,
      },
    ),
    const TurnFailed(deliveryId: 'delivery-1', message: 'failed'),
    const TurnCancelled(deliveryId: 'delivery-1'),
    const TextDelta('Hello 世界'),
    const ReasoningDelta('Thinking'),
    PlanUpdated(const [
      PlanEntrySnapshot(
        content: 'Implement',
        priority: PlanEntryPriority.high,
        status: PlanEntryStatus.inProgress,
      ),
    ]),
    AvailableCommandsUpdated(const [
      AvailableCommandSnapshot(
        name: 'plan',
        description: '',
        inputHint: 'goal',
      ),
    ]),
    ConfigOptionsUpdated(const [
      ConfigOptionSnapshot(
        id: 'model',
        name: 'Model',
        type: 'select',
        currentValue: 'sonnet',
        options: [ConfigChoiceSnapshot(value: 'sonnet', name: 'Sonnet')],
        category: 'model',
      ),
      ConfigOptionSnapshot(
        id: 'verbose',
        name: 'Verbose',
        type: 'boolean',
        currentBoolean: true,
      ),
    ]),
    const CurrentModeUpdated('code'),
    const SessionInfoUpdated(title: 'Chat', updatedAt: '2026-11-26T10:30:00Z'),
    const ToolStarted(
      ToolCallSnapshot(
        id: 'tool-1',
        name: 'shell',
        title: 'Run command',
        status: ToolCallStatus.running,
        inputText: 'dart test',
      ),
    ),
    const ToolUpdated(
      ToolCallSnapshot(
        id: 'tool-1',
        name: 'shell',
        title: 'Run command',
        status: ToolCallStatus.completed,
        inputText: 'dart test',
        outputText: 'All tests passed',
      ),
    ),
    const ToolCompleted(toolCallId: 'tool-1', result: 'exit 0'),
    const ToolCompleted(
      toolCallId: 'tool-1',
      result: 'exit 0',
      snapshot: ToolCallSnapshot(
        id: 'tool-1',
        name: 'execute',
        title: 'Run command',
        status: ToolCallStatus.completed,
        inputText: 'dart test',
        outputText: 'exit 0',
      ),
    ),
    PermissionRequested(interaction),
    const InteractionResolved(interactionId: 'interaction-1'),
    QuestionRequested(
      SeatInteraction(
        id: 'question-1',
        kind: SeatInteractionKind.question,
        title: 'Continue?',
        options: const [
          SeatInteractionOption(
            id: 'yes',
            label: 'Yes',
            kind: SeatInteractionOptionKind.submit,
          ),
        ],
      ),
    ),
    const AuthRequired('Sign in again'),
    BackgroundWorkChanged(const [
      BackgroundWorkItem(
        id: 'background-1',
        label: 'Indexing',
        status: BackgroundWorkStatus.running,
      ),
    ]),
    UsageUpdated(
      UsageSnapshot(
        inputTokens: 10,
        outputTokens: 4,
        cacheReadTokens: 2,
        cacheWriteTokens: 1,
        totalTokens: 17,
        contextWindowTokens: 200000,
        cost: 0.25,
        currency: 'USD',
      ),
    ),
    const PromptAcknowledged(
      deliveryId: 'delivery-1',
      nativeRequestId: 'request-1',
    ),
  ];

  test('every AgentEvent variant round-trips as draft and envelope', () {
    expect(events, hasLength(25));
    for (final event in events) {
      final draft = _draft(event, occurredAt: occurredAt);
      final draftJson = _jsonRoundTrip(codec.encodeDraft(draft));
      expect(codec.decodeDraft(draftJson), draft, reason: '$event');
      expect(codec.decodeDraft(draftJson).payload, isA<AgentEvent>());

      final envelope = _envelope(event, occurredAt: occurredAt);
      final envelopeJson = _jsonRoundTrip(codec.encodeEnvelope(envelope));
      expect(codec.decodeEnvelope(envelopeJson), envelope, reason: '$event');
      expect(codec.encodeEnvelope(envelope), codec.encodeEnvelope(envelope));
    }
  });

  test('interaction resolution round-trips a typed response on the wire', () {
    const response = SeatInteractionResponse(
      interactionId: 'interaction-1',
      payload: {
        'optionId': 'allow',
        'metadata': {'accepted': true},
      },
    );
    const resolved = InteractionResolved(
      interactionId: 'interaction-1',
      response: response,
    );
    final draft = _draft(resolved);
    final draftJson = _jsonRoundTrip(codec.encodeDraft(draft));
    final decodedDraft = codec.decodeDraft(draftJson);
    final decoded = decodedDraft.payload as InteractionResolved;
    expect(decoded.interactionId, resolved.interactionId);
    expect(decoded.response?.interactionId, response.interactionId);
    expect(decoded.response?.payload, response.payload);
    expect(codec.encodeDraft(decodedDraft), draftJson);
    expect((draftJson['payload'] as Map)['response'], {
      'interactionId': 'interaction-1',
      'payload': {
        'optionId': 'allow',
        'metadata': {'accepted': true},
      },
    });

    final envelope = _envelope(resolved);
    final envelopeJson = _jsonRoundTrip(codec.encodeEnvelope(envelope));
    final decodedEnvelope = codec.decodeEnvelope(envelopeJson);
    expect(
      (decodedEnvelope.payload as InteractionResolved).response?.payload,
      response.payload,
    );
    expect(codec.encodeEnvelope(decodedEnvelope), envelopeJson);
  });

  test('interaction resolution accepts absent or null response', () {
    const cancelled = InteractionResolved(interactionId: 'interaction-1');
    final json = codec.encodeDraft(_draft(cancelled));
    expect((json['payload'] as Map).containsKey('response'), isFalse);
    expect(codec.decodeDraft(json).payload, cancelled);
    (json['payload'] as Map)['response'] = null;
    expect(codec.decodeDraft(json).payload, cancelled);
  });

  test(
    'interaction resolution rejects mismatched ids and invalid payloads',
    () {
      final draft = codec.encodeDraft(
        _draft(
          const InteractionResolved(
            interactionId: 'interaction-1',
            response: SeatInteractionResponse(
              interactionId: 'interaction-1',
              payload: {'optionId': 'allow'},
            ),
          ),
        ),
      );
      final payload = draft['payload'] as Map<String, Object?>;
      final response = payload['response'] as Map<String, Object?>;
      final invalidPayloads = <Object?>[
        {
          ...payload,
          'response': {...response, 'interactionId': 'other'},
        },
        {...payload, 'interactionId': ''},
        {...payload, 'response': 'not an object'},
        {
          ...payload,
          'response': {...response}..remove('payload'),
        },
        {
          ...payload,
          'response': {...response, 'payload': []},
        },
        {
          ...payload,
          'response': {
            ...response,
            'payload': {'invalid': double.infinity},
          },
        },
      ];
      for (final invalid in invalidPayloads) {
        expect(
          () => codec.decodeDraft({...draft, 'payload': invalid}),
          throwsFormatException,
          reason: '$invalid',
        );
      }

      final invalid = InteractionResolved(
        interactionId: 'interaction-1',
        response: SeatInteractionResponse(
          interactionId: 'interaction-1',
          payload: {'invalid': DateTime.utc(2026)},
        ),
      );
      expect(() => codec.encodeDraft(_draft(invalid)), throwsFormatException);
    },
  );

  test('optional null event fields remain null rather than empty', () {
    const nullableEvents = <AgentEvent>[
      SessionStarted(),
      SessionEnded(),
      TurnStarted(deliveryId: 'delivery'),
      ToolCompleted(toolCallId: 'tool'),
      PromptAcknowledged(deliveryId: 'delivery'),
    ];
    for (final event in nullableEvents) {
      final draft = _draft(event, cursor: null, nativeEventId: null);
      final decoded = codec.decodeDraft(codec.encodeDraft(draft));
      expect(decoded, draft);
      expect(decoded.sourceCursor, isNull);
      expect(decoded.nativeEventId, isNull);
    }
  });

  test(
    'tool updates carry a complete snapshot with null and empty distinct',
    () {
      const cleared = ToolUpdated(
        ToolCallSnapshot(
          id: 'tool',
          name: 'shell',
          status: ToolCallStatus.completed,
          inputText: '',
          outputText: null,
        ),
      );
      final json = codec.encodeDraft(_draft(cleared));
      final tool = ((json['payload'] as Map)['tool'] as Map);
      expect(
        tool.keys,
        unorderedEquals([
          'id',
          'name',
          'title',
          'status',
          'inputText',
          'outputText',
        ]),
      );
      expect(tool['inputText'], '');
      expect(tool['outputText'], isNull);
      expect(tool.containsKey('patch'), isFalse);

      final decoded = codec.decodeDraft(json).payload as ToolUpdated;
      expect(decoded.tool.inputText, '');
      expect(decoded.tool.outputText, isNull);
      expect(decoded.tool.title, isNull);
      expect(decoded, cleared);
    },
  );

  test('tool completion snapshots round-trip and decode strictly', () {
    const event = ToolCompleted(
      toolCallId: 'tool',
      result: 'done',
      snapshot: ToolCallSnapshot(
        id: 'tool',
        name: 'execute',
        title: 'Run tests',
        status: ToolCallStatus.completed,
        inputText: 'dart test',
        outputText: 'done',
      ),
    );
    final json = codec.encodeDraft(_draft(event));
    final payload = json['payload'] as Map<String, Object?>;
    final snapshot = payload['snapshot'] as Map<String, Object?>;

    expect(
      payload.keys,
      unorderedEquals(['type', 'toolCallId', 'result', 'snapshot']),
    );
    expect(
      snapshot.keys,
      unorderedEquals([
        'id',
        'name',
        'title',
        'status',
        'inputText',
        'outputText',
      ]),
    );
    expect(codec.decodeDraft(json).payload, event);

    final simple = codec.encodeDraft(
      _draft(const ToolCompleted(toolCallId: 'tool')),
    );
    expect((simple['payload'] as Map).containsKey('snapshot'), isFalse);

    final invalidSnapshots = <Object?>[
      {...snapshot, 'id': 'other'},
      {...snapshot, 'status': 'running'},
      {...snapshot, 'unknown': true},
      {...snapshot}..remove('outputText'),
      'not an object',
    ];
    for (final invalid in invalidSnapshots) {
      expect(
        () => codec.decodeDraft({
          ...json,
          'payload': {...payload, 'snapshot': invalid},
        }),
        throwsFormatException,
        reason: '$invalid',
      );
    }
  });

  test('usage null means unknown while zero remains known', () {
    final unknown = UsageUpdated(UsageSnapshot());
    final unknownJson = codec.encodeDraft(_draft(unknown));
    final usage = ((unknownJson['payload'] as Map)['usage'] as Map);
    expect(usage.values, everyElement(isNull));
    final decoded = codec.decodeDraft(unknownJson).payload as UsageUpdated;
    expect(decoded.usage.inputTokens, isNull);
    expect(decoded.usage.outputTokens, isNull);
    expect(decoded.usage.cost, isNull);
    expect(decoded.usage.currency, isNull);

    final zero = UsageUpdated(
      UsageSnapshot(
        inputTokens: 0,
        outputTokens: 0,
        totalTokens: 0,
        contextWindowTokens: 0,
        cost: 0,
      ),
    );
    final zeroUsage =
        codec.decodeDraft(codec.encodeDraft(_draft(zero))).payload
            as UsageUpdated;
    expect(zeroUsage.usage.inputTokens, 0);
    expect(zeroUsage.usage.totalTokens, 0);
    expect(zeroUsage.usage.contextWindowTokens, 0);
    expect(zeroUsage.usage.cost, 0);
    expect(zeroUsage.usage.cacheReadTokens, isNull);
    expect(() => UsageSnapshot(inputTokens: -1), throwsArgumentError);
    expect(() => UsageSnapshot(cost: double.nan), throwsArgumentError);
  });

  test('envelope metadata, sources and cursors are immutable equal values', () {
    final draft = _draft(const TextDelta('text'));
    final envelope = _envelope(const TextDelta('text'));
    expect(codec.decodeDraft(codec.encodeDraft(draft)), draft);
    expect(codec.decodeEnvelope(codec.encodeEnvelope(envelope)), envelope);
    expect(envelope.hashCode, _envelope(const TextDelta('text')).hashCode);
    expect(envelope.copyWithSequence(2), isNot(envelope));

    for (final source in EventSource.values) {
      final value = _envelope(
        const TextDelta('text'),
        source: source,
        cursor: EventCursor(source: source, value: 'cursor-1'),
      );
      expect(codec.decodeEnvelope(codec.encodeEnvelope(value)), value);
    }
    final local = DateTime(2026, 11, 26, 18, 30);
    expect(
      codec
          .decodeEnvelope(
            codec.encodeEnvelope(
              _envelope(const TextDelta('text'), occurredAt: local),
            ),
          )
          .occurredAt,
      occurredAt,
    );
  });

  test(
    'event collections and decoded interaction JSON are defensive copies',
    () {
      final items = <BackgroundWorkItem>[
        const BackgroundWorkItem(
          id: 'background',
          label: 'Working',
          status: BackgroundWorkStatus.pending,
        ),
      ];
      final event = BackgroundWorkChanged(items);
      items.clear();
      expect(event.items, hasLength(1));
      expect(() => event.items.clear(), throwsUnsupportedError);

      final decoded =
          codec
                  .decodeDraft(
                    codec.encodeDraft(_draft(PermissionRequested(interaction))),
                  )
                  .payload
              as PermissionRequested;
      expect(() => decoded.interaction.options.clear(), throwsUnsupportedError);
      expect(() => decoded.interaction.payload.clear(), throwsUnsupportedError);
      expect(
        () => (decoded.interaction.payload['metadata'] as Map).clear(),
        throwsUnsupportedError,
      );
    },
  );

  test('unknown schema, variant and malformed JSON fail explicitly', () {
    final draft = codec.encodeDraft(_draft(const TextDelta('text')));
    final envelope = codec.encodeEnvelope(_envelope(const TextDelta('text')));
    final invalid = <Object?>[
      null,
      <Object?>[],
      {...draft, 'schemaVersion': 2},
      {...draft, 'schemaVersion': 1.0},
      {...draft, 'schemaVersion': '1'},
      {...draft, 'unknown': true},
      {
        ...draft,
        'payload': {'type': 'futureEvent'},
      },
      {
        ...draft,
        'payload': {'type': 'textDelta'},
      },
      {
        ...draft,
        'payload': {'type': 'textDelta', 'text': 1},
      },
      {...draft, 'source': 'unknown'},
      {...draft, 'occurredAt': '2026-11-26T10:30:00'},
      {
        ...draft,
        'seat': {'sessionId': 'session'},
      },
      {...envelope, 'schemaVersion': 2},
      {...envelope, 'sequence': -1},
      {...envelope, 'sequence': 1.5},
      {...envelope, 'agentId': 'Invalid Agent'},
      {
        ...envelope,
        'sourceCursor': {'source': 'acp', 'value': 1},
      },
      {
        ...draft,
        'payload': {
          'type': 'toolUpdated',
          'tool': {'id': 'tool', 'name': 'shell', 'status': 'running'},
        },
      },
      {
        ...draft,
        'payload': {
          'type': 'usageUpdated',
          'usage': {
            'inputTokens': -1,
            'outputTokens': null,
            'cacheReadTokens': null,
            'cacheWriteTokens': null,
            'totalTokens': null,
            'contextWindowTokens': null,
            'cost': null,
            'currency': null,
          },
        },
      },
    ];
    for (final value in invalid) {
      final decode = value is Map && value.containsKey('eventId')
          ? codec.decodeEnvelope
          : codec.decodeDraft;
      expect(() => decode(value), throwsFormatException, reason: '$value');
    }
  });

  test('interaction payload rejects non-JSON values on both boundaries', () {
    final invalidPayload = SeatInteraction(
      id: 'interaction',
      kind: SeatInteractionKind.permission,
      title: 'Permission',
      options: const [],
      payload: {'invalid': DateTime.utc(2026)},
    );
    expect(
      () => codec.encodeDraft(_draft(PermissionRequested(invalidPayload))),
      throwsFormatException,
    );
    final json = codec.encodeDraft(_draft(PermissionRequested(interaction)));
    ((json['payload'] as Map)['interaction'] as Map)['payload'] = {
      'invalid': double.infinity,
    };
    expect(() => codec.decodeDraft(json), throwsFormatException);
  });

  test('event storage, journal, publisher and ingress expose narrow ports', () {
    expect(_Storage(), isA<EventStorage>());
    expect(_Journal(), isA<RuntimeEventJournal>());
    expect(_Publisher(), isA<EventPublisher>());
    expect(_Ingress(), isA<RuntimeEventIngress>());
    const missing = EventStorageStat(
      exists: false,
      isFile: false,
      isDirectory: false,
    );
    const entry = EventStorageEntry(
      path: '/journal/event.jsonl',
      stat: missing,
    );
    expect(
      entry,
      const EventStorageEntry(path: '/journal/event.jsonl', stat: missing),
    );
  });
}

Map<String, Object?> _jsonRoundTrip(Map<String, Object?> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, Object?>;

EventDraft _draft(
  AgentEvent payload, {
  DateTime? occurredAt,
  EventSource source = EventSource.acp,
  EventCursor? cursor = const EventCursor(source: EventSource.acp, value: '1'),
  String? nativeEventId = 'native-event',
}) => EventDraft(
  seat: const EventSeatRef(sessionId: 'session', memberId: 'member'),
  agentId: const AgentId('fake'),
  source: source,
  sourceCursor: cursor,
  occurredAt: occurredAt ?? _occurredAt,
  nativeEventId: nativeEventId,
  payload: payload,
);

EventEnvelope _envelope(
  AgentEvent payload, {
  DateTime? occurredAt,
  EventSource source = EventSource.acp,
  EventCursor? cursor = const EventCursor(source: EventSource.acp, value: '1'),
}) => EventEnvelope(
  eventId: 'event',
  seat: const EventSeatRef(sessionId: 'session', memberId: 'member'),
  agentId: const AgentId('fake'),
  sequence: 0,
  occurredAt: occurredAt ?? _occurredAt,
  source: source,
  sourceCursor: cursor,
  nativeEventId: 'native-event',
  payload: payload,
);

final _occurredAt = DateTime.utc(2026, 11, 26, 10, 30);

extension on EventEnvelope {
  EventEnvelope copyWithSequence(int sequence) => EventEnvelope(
    eventId: eventId,
    seat: seat,
    agentId: agentId,
    sequence: sequence,
    occurredAt: occurredAt,
    source: source,
    sourceCursor: sourceCursor,
    nativeEventId: nativeEventId,
    payload: payload,
  );
}

final class _Storage implements EventStorage {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _Journal implements RuntimeEventJournal {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _Publisher implements EventPublisher {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _Ingress implements RuntimeEventIngress {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
