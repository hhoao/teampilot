import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'transcript.dart';

String _fingerprint(List<AiMessage> messages) => [
  for (final m in messages)
    '${m.id}|${m.role.name}|${[
      for (final p in m.parts)
        switch (p) {
          AiTextPart(:final text) => 'text:$text',
          AiReasoningPart(:final text) => 'reason:$text',
          AiToolCallPart(:final toolCallId, :final toolName) =>
            'tool:$toolCallId:$toolName',
          AiCompactionPart(:final compactionId) => 'compact:$compactionId',
        },
    ].join(',')}',
].join('\n');

void main() {
  test('same parameters produce identical messages', () {
    final a = ChatBenchTranscript(seed: 7)
      ..userTurn('q')
      ..assistantMarkdown(chars: 300)
      ..toolChain(tools: 4);
    final b = ChatBenchTranscript(seed: 7)
      ..userTurn('q')
      ..assistantMarkdown(chars: 300)
      ..toolChain(tools: 4);

    expect(_fingerprint(a.messages), _fingerprint(b.messages));
  });

  test('assistantMarkdown hits the exact character target', () {
    final t = ChatBenchTranscript()..assistantMarkdown(chars: 1234);
    final part = t.messages.single.parts.single as AiTextPart;
    expect(part.text.length, 1234);
  });

  test('initialText starts the streaming tip empty', () {
    final t = ChatBenchTranscript()
      ..assistantMarkdown(chars: 500, initialText: '');
    final part = t.messages.single.parts.single as AiTextPart;
    expect(part.text, isEmpty);
    expect(t.streamText.length, 500);
  });

  test('withStreamText replaces only the stream target', () {
    final t = ChatBenchTranscript()
      ..userTurn('u')
      ..assistantMarkdown(chars: 100);

    final next = t.withStreamText('abc');

    expect((next.last.parts.single as AiTextPart).text, 'abc');
    expect(next.first, same(t.messages.first));
  });

  test('toolChain ends with a reasoning part', () {
    final t = ChatBenchTranscript()..toolChain(tools: 6);
    final parts = t.messages.single.parts;
    expect(parts.last, isA<AiReasoningPart>());
    expect(parts.whereType<AiToolCallPart>().length, 6);
  });

  test('withStreamText replaces the trailing reasoning part', () {
    final t = ChatBenchTranscript()..toolChain(tools: 3);
    final next = t.withStreamText('thinking more');
    expect((next.single.parts.last as AiReasoningPart).text, 'thinking more');
  });
}
