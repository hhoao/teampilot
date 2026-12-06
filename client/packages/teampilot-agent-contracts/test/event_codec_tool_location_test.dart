import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  const codec = AgentEventCodec();
  final occurredAt = DateTime.utc(2026, 12, 6, 10, 30);

  EventDraft draft(AgentEvent payload) => EventDraft(
    seat: const EventSeatRef(sessionId: 'session', memberId: 'member'),
    agentId: const AgentId('fake'),
    source: EventSource.acp,
    sourceCursor: const EventCursor(source: EventSource.acp, value: '1'),
    occurredAt: occurredAt,
    nativeEventId: 'native-event',
    payload: payload,
  );

  Map<String, Object?> toolDraft(Map<String, Object?> tool) => {
    'schemaVersion': AgentEventCodec.schemaVersion,
    'seat': {'sessionId': 'session', 'memberId': 'member'},
    'agentId': 'fake',
    'occurredAt': occurredAt.toUtc().toIso8601String(),
    'source': 'acp',
    'payload': {'type': 'toolStarted', 'tool': tool},
  };

  Map<String, Object?> jsonRoundTrip(Map<String, Object?> value) =>
      jsonDecode(jsonEncode(value)) as Map<String, Object?>;

  test('a tool kind and its locations survive the journal round trip', () {
    const event = ToolStarted(
      ToolCallSnapshot(
        id: 'read-1',
        name: 'read',
        title: 'Read a.txt',
        status: ToolCallStatus.completed,
        kind: ToolCallKind.read,
        locations: [
          ToolLocationSnapshot(path: '/w/a.txt', line: 42),
          ToolLocationSnapshot(path: '/w/b.txt'),
        ],
      ),
    );

    final json = jsonRoundTrip(codec.encodeDraft(draft(event)));
    final decoded = codec.decodeDraft(json).payload;

    expect(decoded, event);
    final tool = (decoded as ToolStarted).tool;
    expect(tool.kind, ToolCallKind.read);
    expect(tool.locations, const [
      ToolLocationSnapshot(path: '/w/a.txt', line: 42),
      ToolLocationSnapshot(path: '/w/b.txt'),
    ]);
  });

  test('a tool event without kind or locations still decodes', () {
    const event = ToolStarted(
      ToolCallSnapshot(
        id: 'read-1',
        name: 'read',
        status: ToolCallStatus.completed,
      ),
    );

    final decoded = codec.decodeDraft(
      jsonRoundTrip(codec.encodeDraft(draft(event))),
    ).payload;

    final tool = (decoded as ToolStarted).tool;
    expect(tool.kind, isNull);
    expect(tool.locations, isEmpty);
  });

  test('an unknown tool kind degrades to other', () {
    final decoded = codec.decodeDraft(
      toolDraft({
        'id': 'read-1',
        'name': 'read',
        'title': null,
        'status': 'running',
        'inputText': null,
        'outputText': null,
        'kind': 'teleport',
      }),
    ).payload;

    expect((decoded as ToolStarted).tool.kind, ToolCallKind.other);
  });

  test('a location line below one is dropped, the path is kept', () {
    final decoded = codec.decodeDraft(
      toolDraft({
        'id': 'read-1',
        'name': 'read',
        'title': null,
        'status': 'running',
        'inputText': null,
        'outputText': null,
        'locations': [
          {'path': '/w/a.txt', 'line': 0},
        ],
      }),
    ).payload;

    expect((decoded as ToolStarted).tool.locations, const [
      ToolLocationSnapshot(path: '/w/a.txt'),
    ]);
  });
}
