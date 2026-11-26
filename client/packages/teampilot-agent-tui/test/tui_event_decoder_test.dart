import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

import '../../teampilot-agent-contracts/test/fixtures/canonical_agent_events.dart';

void main() {
  const decoder = ConservativeTuiEventDecoder();
  final occurredAt = DateTime.utc(2026, 11, 27, 10, 30);
  const cursor = EventCursor(source: EventSource.hook, value: 'native-7');

  test('canonical fixture decodes to protocol-neutral event shapes', () {
    final events = [
      for (final record in canonicalAgentEventRecords)
        ...decoder.decode(
          TuiContentObserved(
            payload: record,
            nativeEventId: record['nativeEventId'] as String?,
          ),
        ),
    ];

    expect(events.map((event) => event.payload), expectedCanonicalAgentEvents);
    expect(
      events.map((event) => event.nativeEventId),
      canonicalAgentEventRecords.map((record) => record['nativeEventId']),
    );
  });

  test('decodes structured text and preserves observation metadata', () {
    final events = decoder.decode(
      TuiContentObserved(
        payload: const {
          'type': 'text',
          'text': 'Hello 世界',
          'futureTextField': {'ignored': true},
        },
        sourceCursor: cursor,
        nativeEventId: 'content-7',
        occurredAt: occurredAt,
      ),
    );

    expect(events, [
      SeatContentEvent(
        payload: const TextDelta('Hello 世界'),
        sourceCursor: cursor,
        nativeEventId: 'content-7',
        occurredAt: occurredAt,
      ),
    ]);
  });

  test('decodes complete tool start and update snapshots without patches', () {
    final started = decoder.decode(
      const TuiContentObserved(
        payload: {
          'type': 'tool_start',
          'tool': {
            'id': 'tool-1',
            'name': 'shell',
            'title': 'Run command',
            'status': 'running',
            'inputText': 'dart test',
            'futureToolField': true,
          },
          'ignored': 1,
        },
      ),
    );
    final updated = decoder.decode(
      const TuiContentObserved(
        payload: {
          'type': 'tool_update',
          'id': 'tool-1',
          'name': 'shell',
          'status': 'completed',
          'inputText': '',
          'outputText': 'All tests passed',
        },
      ),
    );

    expect(started.single.payload, const ToolStarted(_runningTool));
    expect(updated.single.payload, const ToolUpdated(_completedTool));
    expect((updated.single.payload as ToolUpdated).tool.outputText, isNotNull);
  });

  test('decodes tool completion with absent and explicit results', () {
    final absent = decoder.decode(
      const TuiContentObserved(
        payload: {'type': 'tool_complete', 'toolCallId': 'tool-1'},
      ),
    );
    final explicit = decoder.decode(
      const TuiContentObserved(
        payload: {
          'type': 'toolCompleted',
          'toolCallId': 'tool-1',
          'result': '',
          'ignored': true,
        },
      ),
    );

    expect(absent.single.payload, const ToolCompleted(toolCallId: 'tool-1'));
    expect(
      explicit.single.payload,
      const ToolCompleted(toolCallId: 'tool-1', result: ''),
    );
  });

  test('decodes usage while preserving unknown nulls and known zeroes', () {
    final events = decoder.decode(
      const TuiContentObserved(
        payload: {
          'type': 'usage',
          'usage': {
            'inputTokens': 0,
            'outputTokens': 4,
            'cacheReadTokens': null,
            'cacheWriteTokens': 1,
            'totalTokens': 5,
            'cost': 0.25,
            'currency': 'USD',
            'futureUsageField': 'ignored',
          },
        },
      ),
    );
    final unknown = decoder.decode(
      const TuiContentObserved(payload: {'type': 'usageUpdated'}),
    );

    expect(
      events.single.payload,
      UsageUpdated(
        UsageSnapshot(
          inputTokens: 0,
          outputTokens: 4,
          cacheWriteTokens: 1,
          totalTokens: 5,
          cost: 0.25,
          currency: 'USD',
        ),
      ),
    );
    expect(unknown.single.payload, UsageUpdated(UsageSnapshot()));
  });

  test('unsupported decoder explicitly advertises no structured source', () {
    const decoder = UnsupportedTuiEventDecoder();

    expect(decoder.supportsStructuredContent, isFalse);
    expect(
      decoder.decode(
        const TuiContentObserved(payload: {'type': 'text', 'text': 'ignored'}),
      ),
      isEmpty,
    );
    expect(
      const ConservativeTuiEventDecoder().supportsStructuredContent,
      isTrue,
    );
  });

  test('unknown event types return empty instead of guessing content', () {
    for (final payload in <Map<String, Object?>>[
      const {'type': 'futureEvent', 'text': 'not text'},
      const {'type': 'tool', 'id': 'tool-1'},
      const {'text': 'missing type'},
      const {'type': 1},
    ]) {
      expect(decoder.decode(TuiContentObserved(payload: payload)), isEmpty);
    }
  });

  test('malformed known payloads are rejected without coercing values', () {
    final malformed = <Map<String, Object?>>[
      const {'type': 'text', 'text': 1},
      const {'type': 'tool_start', 'id': 'tool', 'name': 'shell'},
      const {
        'type': 'tool_update',
        'tool': {'id': 'tool', 'name': 'shell', 'status': 'unknown'},
      },
      const {'type': 'tool_complete', 'toolCallId': ''},
      const {'type': 'usage', 'inputTokens': -1},
      const {'type': 'usage', 'outputTokens': 1.5},
      const {'type': 'usage', 'cost': double.nan},
      const {'type': 'usage', 'currency': 1},
    ];

    for (final payload in malformed) {
      expect(
        decoder.decode(TuiContentObserved(payload: payload)),
        isEmpty,
        reason: '$payload',
      );
    }
  });
}

const _runningTool = ToolCallSnapshot(
  id: 'tool-1',
  name: 'shell',
  title: 'Run command',
  status: ToolCallStatus.running,
  inputText: 'dart test',
);

const _completedTool = ToolCallSnapshot(
  id: 'tool-1',
  name: 'shell',
  status: ToolCallStatus.completed,
  inputText: '',
  outputText: 'All tests passed',
);
