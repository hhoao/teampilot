import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_headless/teampilot_agent_headless.dart';
import 'package:test/test.dart';

import '../../teampilot-agent-contracts/test/fixtures/canonical_agent_events.dart';

void main() {
  test('canonical fixture decodes to protocol-neutral event shapes', () {
    final decoder = JsonlHeadlessOutputDecoder();
    final events = [
      for (final record in canonicalAgentEventRecords)
        ...decoder.decode(jsonEncode(record)).events,
    ];

    expect(events.map((event) => event.payload), expectedCanonicalAgentEvents);
    expect(
      events.map((event) => event.nativeEventId),
      canonicalAgentEventRecords.map((record) => record['nativeEventId']),
    );
  });

  test('raw decoder preserves stdout and falls back to trimmed text', () {
    const decoder = RawHeadlessOutputDecoder();

    expect(
      decoder.decode('hello'),
      const HeadlessOutput(
        line: 'hello',
        events: [SeatContentEvent(payload: TextDelta('hello'))],
      ),
    );
    expect(
      decoder.finalize(
        rawStdout: '  hello\nworld  ',
        stderr: 'warning',
        exitCode: 0,
      ),
      const HeadlessResult(
        text: 'hello\nworld',
        rawStdout: '  hello\nworld  ',
        stderr: 'warning',
        exitCode: 0,
      ),
    );
  });

  test('raw decoder emits one text delta per non-empty line', () {
    const decoder = RawHeadlessOutputDecoder();

    expect(
      decoder.decode('hello'),
      const HeadlessOutput(
        line: 'hello',
        events: [SeatContentEvent(payload: TextDelta('hello'))],
      ),
    );
    expect(decoder.decode('  ').events.single.payload, const TextDelta('  '));
    expect(decoder.decode(''), const HeadlessOutput(line: ''));
  });

  test('JSONL decoder emits a result-only response as typed text', () {
    final decoder = JsonlHeadlessOutputDecoder();

    final result = decoder.decode(
      '{"event":"result","result":"answer","nativeEventId":"result-1"}',
    );

    expect(result.resultText, 'answer');
    expect(result.events, const [
      SeatContentEvent(payload: TextDelta('answer'), nativeEventId: 'result-1'),
    ]);
    expect(
      decoder.finalize(rawStdout: 'wire', stderr: '', exitCode: 0).text,
      'answer',
    );
  });

  test(
    'JSONL decoder maps text and terminal result without duplicating it',
    () {
      final decoder = JsonlHeadlessOutputDecoder();

      final text = decoder.decode('{"event":"text","text":"answer"}');
      expect(text.events, const [
        SeatContentEvent(payload: TextDelta('answer')),
      ]);
      expect(text.resultText, isNull);

      final result = decoder.decode('{"event":"result","result":"answer"}');
      expect(result.resultText, 'answer');
      expect(result.events, isEmpty);
      expect(
        decoder.finalize(rawStdout: 'wire', stderr: '', exitCode: 0).text,
        'answer',
      );
    },
  );

  test('empty streamed text does not suppress a terminal result', () {
    final decoder = JsonlHeadlessOutputDecoder();

    final empty = decoder.decode('{"event":"text","text":""}');
    expect(empty.events, const [SeatContentEvent(payload: TextDelta(''))]);

    final result = decoder.decode(
      '{"event":"result","result":"answer","nativeEventId":"result-1"}',
    );
    expect(result.resultText, 'answer');
    expect(result.events, const [
      SeatContentEvent(payload: TextDelta('answer'), nativeEventId: 'result-1'),
    ]);
    expect(
      decoder.finalize(rawStdout: 'wire', stderr: '', exitCode: 0).text,
      'answer',
    );
  });

  test(
    'JSONL decoder maps complete tool snapshots without merging patches',
    () {
      final decoder = JsonlHeadlessOutputDecoder();

      final started = decoder.decode(
        '{"event":"tool_start","tool":'
        '{"id":"call-1","name":"Read","status":"pending","title":"source"}}',
      );
      expect(
        started.events.single.payload,
        const ToolStarted(
          ToolCallSnapshot(
            id: 'call-1',
            name: 'Read',
            status: ToolCallStatus.pending,
            title: 'source',
          ),
        ),
      );

      final updated = decoder.decode(
        '{"event":"tool_update","tool":'
        '{"id":"call-1","name":"Read","status":"running",'
        '"inputText":"path","outputText":"partial"}}',
      );
      expect(
        updated.events.single.payload,
        const ToolUpdated(
          ToolCallSnapshot(
            id: 'call-1',
            name: 'Read',
            status: ToolCallStatus.running,
            inputText: 'path',
            outputText: 'partial',
          ),
        ),
      );

      final completed = decoder.decode(
        '{"event":"tool_complete","toolCallId":"call-1","result":"done"}',
      );
      expect(
        completed.events.single.payload,
        const ToolCompleted(toolCallId: 'call-1', result: 'done'),
      );
    },
  );

  test('JSONL decoder preserves unknown usage fields as null', () {
    final decoder = JsonlHeadlessOutputDecoder();

    final known = decoder.decode(
      '{"event":"usage","usage":{"inputTokens":12,"outputTokens":3,'
      '"totalTokens":15,"cost":0.25,"currency":"USD"}}',
    );
    expect(
      known.events.single.payload,
      UsageUpdated(
        UsageSnapshot(
          inputTokens: 12,
          outputTokens: 3,
          totalTokens: 15,
          cost: 0.25,
          currency: 'USD',
        ),
      ),
    );

    final unknown = decoder.decode('{"event":"usage"}');
    expect(unknown.events.single.payload, UsageUpdated(UsageSnapshot()));
  });

  test('JSONL decoder preserves native identity and cursor metadata', () {
    final decoder = JsonlHeadlessOutputDecoder();

    final output = decoder.decode(
      '{"event":"text","text":"hello","nativeEventId":"native-1",'
      '"sourceCursor":{"source":"acp","value":"42"},'
      '"occurredAt":"2026-11-27T00:00:00Z"}',
    );

    expect(
      output.events.single,
      SeatContentEvent(
        payload: const TextDelta('hello'),
        nativeEventId: 'native-1',
        sourceCursor: const EventCursor(source: EventSource.acp, value: '42'),
        occurredAt: DateTime.utc(2026, 11, 27),
      ),
    );
  });

  test('JSONL decoder ignores unknown events and blank lines', () {
    final decoder = JsonlHeadlessOutputDecoder();

    expect(
      decoder.decode('{"event":"future_event","text":"do not infer"}'),
      const HeadlessOutput(
        line: '{"event":"future_event","text":"do not infer"}',
      ),
    );
    expect(decoder.decode(''), const HeadlessOutput(line: ''));
  });

  test('JSONL decoder rejects malformed JSON and invalid typed fields', () {
    final decoder = JsonlHeadlessOutputDecoder();

    expect(() => decoder.decode('{'), throwsFormatException);
    expect(() => decoder.decode('[]'), throwsFormatException);
    expect(
      () => decoder.decode('{"event":"text","text":42}'),
      throwsFormatException,
    );
    expect(
      () => decoder.decode('{"event":"usage","inputTokens":-1}'),
      throwsFormatException,
    );
  });

  test('agent decoder can unwrap a terminal JSON result', () {
    final decoder = _JsonResultDecoder();

    expect(
      decoder.decode('{"type":"result","result":"answer"}'),
      const HeadlessOutput(
        line: '{"type":"result","result":"answer"}',
        resultText: 'answer',
      ),
    );
    expect(
      decoder.finalize(rawStdout: 'raw', stderr: '', exitCode: 0).text,
      'answer',
    );
  });

  test('decoder finalization can fail explicitly', () {
    final decoder = _FailingDecoder();

    expect(
      () => decoder.finalize(rawStdout: '', stderr: '', exitCode: 0),
      throwsStateError,
    );
  });
}

final class _JsonResultDecoder implements HeadlessOutputDecoder {
  String? _result;

  @override
  HeadlessOutput decode(String line) {
    final decoded = jsonDecode(line);
    if (decoded is Map && decoded['type'] == 'result') {
      _result = decoded['result'] as String;
      return HeadlessOutput(line: line, resultText: _result);
    }
    return HeadlessOutput(line: line);
  }

  @override
  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  }) => HeadlessResult(
    text: _result ?? rawStdout.trim(),
    rawStdout: rawStdout,
    stderr: stderr,
    exitCode: exitCode,
  );
}

final class _FailingDecoder implements HeadlessOutputDecoder {
  @override
  HeadlessOutput decode(String line) => HeadlessOutput(line: line);

  @override
  HeadlessResult finalize({
    required String rawStdout,
    required String stderr,
    required int exitCode,
  }) => throw StateError('bad result');
}
