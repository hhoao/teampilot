import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter_test/flutter_test.dart';

AiMessage _assistant(String id, List<AiMessagePart> parts) =>
    AiMessage(id: id, role: AiRole.assistant, parts: parts);

List<AiMessagePart> _cycleParts(int cycles) => [
      for (var i = 0; i < cycles; i++) ...[
        AiReasoningPart(text: 'r${i}a'),
        AiReasoningPart(text: 'r${i}b'),
        AiReasoningPart(text: 'r${i}c'),
        AiTextPart(text: 't$i'),
      ],
    ];

void main() {
  test('text-only assistant message splits every 24 nodes', () {
    final message = _assistant(
      'a0',
      [for (var i = 0; i < 60; i++) AiTextPart(text: 't$i')],
    );
    final chunks = buildMessageChunks([
      const AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'hi')]),
      message,
    ]);
    final sliced = [for (final c in chunks) if (c.messageId == 'a0') c];
    expect(chunks.length, 4); // the user message keeps its own whole chunk
    expect(chunks.first.id, 'u0/u0');
    expect(sliced.length, 3);
    expect(
      [for (final c in sliced) (c.partStart, c.partEnd)],
      [(0, 24), (24, 48), (48, 60)],
    );
    expect(sliced.first.id, 'u0/a0');
    expect(sliced[1].id, 'u0/a0#24');
  });

  test('cuts only on grouping node boundaries and never inside a chain', () {
    final parts = _cycleParts(20); // 40 nodes: chain(3 reasoning) + text, ×20
    final chunks = buildMessageChunks([
      const AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'hi')]),
      _assistant('a0', parts),
    ]);
    final sliced = [for (final c in chunks) if (c.messageId == 'a0') c];
    expect(sliced.length, 2);
    for (final chunk in sliced) {
      final startsAtBoundary = chunk.partStart == 0 ||
          parts[chunk.partStart] is AiTextPart;
      expect(startsAtBoundary, isTrue, reason: 'chunk ${chunk.id} starts inside a chain');
    }
    var next = 0;
    for (final chunk in sliced) {
      expect(chunk.partStart, next);
      next = chunk.partEnd;
    }
    expect(next, parts.length);
  });

  test('turnIndex follows buildTurns grouping', () {
    final chunks = buildMessageChunks([
      const AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'a')]),
      _assistant('a0', [for (var i = 0; i < 60; i++) AiTextPart(text: 't$i')]),
      const AiMessage(id: 'u1', role: AiRole.user, parts: [AiTextPart(text: 'b')]),
    ]);
    expect(chunks.where((c) => c.messageId == 'a0').map((c) => c.turnIndex).toSet(), {0});
    expect(chunks.last.messageId, 'u1');
    expect(chunks.last.partStart, 0);
    expect(chunks.last.partEnd, 1);
  });

  test('user and short assistant messages are not sliced', () {
    final chunks = buildMessageChunks([
      const AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'a')]),
      _assistant('a0', [for (var i = 0; i < 10; i++) AiTextPart(text: 't$i')]),
    ]);
    expect(chunks.where((c) => c.messageId == 'a0').length, 1);
  });

  test('ids stay stable when the tip appends a part', () {
    List<AiMessage> build(int extra) => [
          const AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'hi')]),
          _assistant('a0', [for (var i = 0; i < 60 + extra; i++) AiTextPart(text: 't$i')]),
        ];
    final before = buildMessageChunks(build(0)).map((c) => c.id).toList();
    final after = buildMessageChunks(build(1)).map((c) => c.id).toList();
    expect(after, before);
  });

  test('legacy turn chunks preserve turn ids and message membership', () {
    final turns = buildTurns([
      const AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'a')]),
      _assistant('a0', [for (var i = 0; i < 60; i++) AiTextPart(text: 't$i')]),
    ]);
    final chunks = buildTurnChunks(turns);
    expect(chunks.single.id, turns.single.id);
    expect(chunks.single.messageIds, ['u0', 'a0']);
    expect(chunks.single.messageId, isNull);
    expect(chunks.single.turnIndex, 0);
  });

  test('estimateNodeHeight scales text and flattens chains', () {
    expect(estimateNodeHeight(const AiRenderChainOfThought([])), 34);
    expect(estimateNodeHeight(const AiRenderPart(AiTextPart(text: 'x'))), 60);
    final long = estimateNodeHeight(AiRenderPart(AiTextPart(text: 'x' * 2000)));
    expect(long, greaterThan(500));
  });
}
