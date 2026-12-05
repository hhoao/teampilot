part of 'event_codec_test.dart';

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
