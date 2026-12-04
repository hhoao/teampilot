import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  const codec = AgentEventCodec();
  final occurredAt = DateTime.utc(2026, 11, 26, 10, 30);

  EventDraft draft(AgentEvent payload) => EventDraft(
    seat: const EventSeatRef(sessionId: 'session', memberId: 'member'),
    agentId: const AgentId('fake'),
    source: EventSource.acp,
    sourceCursor: const EventCursor(source: EventSource.acp, value: '1'),
    occurredAt: occurredAt,
    nativeEventId: 'native-event',
    payload: payload,
  );

  Map<String, Object?> jsonRoundTrip(Map<String, Object?> value) =>
      jsonDecode(jsonEncode(value)) as Map<String, Object?>;

  test('a tool diff survives the journal round trip', () {
    const event = ToolStarted(
      ToolCallSnapshot(
        id: 'edit-1',
        name: 'edit',
        status: ToolCallStatus.completed,
        diffs: [
          ToolDiffSnapshot(
            path: '/w/a.txt',
            oldText: 'one\ntwo',
            newText: 'one\nTWO',
          ),
        ],
      ),
    );

    final json = jsonRoundTrip(codec.encodeDraft(draft(event)));
    final decoded = codec.decodeDraft(json).payload;

    expect(decoded, event);
    expect((decoded as ToolStarted).tool.diffs, const [
      ToolDiffSnapshot(
        path: '/w/a.txt',
        oldText: 'one\ntwo',
        newText: 'one\nTWO',
      ),
    ]);
  });

  test('a tool event without diffs still decodes', () {
    const event = ToolStarted(
      ToolCallSnapshot(
        id: 'read-1',
        name: 'read',
        status: ToolCallStatus.completed,
      ),
    );

    final json = jsonRoundTrip(codec.encodeDraft(draft(event)));
    final toolJson =
        (json['payload'] as Map<String, Object?>)['tool']
            as Map<String, Object?>;
    expect(toolJson.containsKey('diffs'), isFalse);

    final decoded = codec.decodeDraft(json).payload as ToolStarted;
    expect(decoded.tool.diffs, isEmpty);
    expect(decoded, event);
  });
}
