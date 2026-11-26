import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/agent_runtime/hook_event_decoder.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import '../../../packages/teampilot-agent-contracts/test/fixtures/canonical_agent_events.dart';

void main() {
  test('canonical fixture decodes to protocol-neutral event shapes', () {
    final occurredAt = DateTime.utc(2026, 11, 27, 12);
    final events = [
      for (final record in canonicalAgentEventRecords)
        ...decodeHookEvent(
          record,
          nativeEventId: record['nativeEventId'] as String?,
          occurredAt: occurredAt,
        ),
    ];

    expect(events.map((event) => event.payload), expectedCanonicalAgentEvents);
    expect(
      events.map((event) => event.nativeEventId),
      canonicalAgentEventRecords.map((record) => record['nativeEventId']),
    );
    expect(
      events.map((event) => event.sourceCursor),
      everyElement(
        isA<EventCursor>().having(
          (cursor) => cursor.source,
          'source',
          EventSource.hook,
        ),
      ),
    );
    expect(events.map((event) => event.occurredAt), everyElement(occurredAt));
  });

  test('unknown and malformed payloads do not invent typed content', () {
    expect(
      decodeHookEvent(const {'type': 'futureEvent', 'text': 'ignored'}),
      isEmpty,
    );
    expect(decodeHookEvent(const {'type': 'text', 'text': 42}), isEmpty);
    expect(
      decodeHookEvent(const {'type': 'usage', 'inputTokens': -1}),
      isEmpty,
    );
    expect(
      decodeHookEvent(const {'type': 'tool_start', 'id': 'tool-1'}),
      isEmpty,
    );
  });
}
