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

/// Chunks a message list through the entries contract the viewport uses.
List<ThreadChunk> _chunks(
  List<AiMessage> messages, {
  MessageChunkCache? cache,
}) =>
    buildEntryChunks([for (final m in messages) MessageEntry(m)], cache: cache);

void main() {
  test('text-only assistant message splits every chunk target nodes', () {
    final message = _assistant('a0', [
      for (var i = 0; i < 60; i++) AiTextPart(text: 't$i'),
    ]);
    final chunks = _chunks([
      const AiMessage(
        id: 'u0',
        role: AiRole.user,
        parts: [AiTextPart(text: 'hi')],
      ),
      message,
    ]);
    final sliced = [
      for (final c in chunks)
        if (c.messageId == 'a0') c,
    ];
    expect(chunks.length, 6); // the user message keeps its own whole chunk
    expect(chunks.first.id, 'u0/u0');
    expect(sliced.length, 5);
    expect(
      [for (final c in sliced) (c.partStart, c.partEnd)],
      [(0, 12), (12, 24), (24, 36), (36, 48), (48, 60)],
    );
    expect(sliced.first.id, 'u0/a0');
    expect(sliced[1].id, 'u0/a0#12');
  });

  test('cuts only on grouping node boundaries and never inside a chain', () {
    final parts = _cycleParts(20); // 40 nodes: chain(3 reasoning) + text, ×20
    final chunks = _chunks([
      const AiMessage(
        id: 'u0',
        role: AiRole.user,
        parts: [AiTextPart(text: 'hi')],
      ),
      _assistant('a0', parts),
    ]);
    final sliced = [
      for (final c in chunks)
        if (c.messageId == 'a0') c,
    ];
    expect(sliced.length, 4);
    for (final chunk in sliced) {
      final startsAtBoundary =
          chunk.partStart == 0 || parts[chunk.partStart] is AiTextPart;
      expect(
        startsAtBoundary,
        isTrue,
        reason: 'chunk ${chunk.id} starts inside a chain',
      );
    }
    var next = 0;
    for (final chunk in sliced) {
      expect(chunk.partStart, next);
      next = chunk.partEnd;
    }
    expect(next, parts.length);
  });

  test('turnIndex follows buildTurns grouping', () {
    final chunks = _chunks([
      const AiMessage(
        id: 'u0',
        role: AiRole.user,
        parts: [AiTextPart(text: 'a')],
      ),
      _assistant('a0', [for (var i = 0; i < 60; i++) AiTextPart(text: 't$i')]),
      const AiMessage(
        id: 'u1',
        role: AiRole.user,
        parts: [AiTextPart(text: 'b')],
      ),
    ]);
    expect(
      chunks.where((c) => c.messageId == 'a0').map((c) => c.turnIndex).toSet(),
      {0},
    );
    expect(chunks.last.messageId, 'u1');
    expect(chunks.last.partStart, 0);
    expect(chunks.last.partEnd, 1);
  });

  test('user and short assistant messages are not sliced', () {
    final chunks = _chunks([
      const AiMessage(
        id: 'u0',
        role: AiRole.user,
        parts: [AiTextPart(text: 'a')],
      ),
      _assistant('a0', [for (var i = 0; i < 10; i++) AiTextPart(text: 't$i')]),
    ]);
    expect(chunks.where((c) => c.messageId == 'a0').length, 1);
  });

  test('ids stay stable when the tip appends a part', () {
    List<AiMessage> build(int extra) => [
      const AiMessage(
        id: 'u0',
        role: AiRole.user,
        parts: [AiTextPart(text: 'hi')],
      ),
      _assistant('a0', [
        for (var i = 0; i < 60 + extra; i++) AiTextPart(text: 't$i'),
      ]),
    ];
    final before = _chunks(build(0)).map((c) => c.id).toList();
    final after = _chunks(build(1)).map((c) => c.id).toList();
    // Appending may open one more tail slice, but every existing id survives.
    expect(after.take(before.length).toList(), before);
  });

  test('MessageChunkCache reuses unchanged messages across updates', () {
    final user = const AiMessage(
      id: 'u0',
      role: AiRole.user,
      parts: [AiTextPart(text: 'hi')],
    );
    final assistant = _assistant('a0', [
      for (var i = 0; i < 60; i++) AiTextPart(text: 't$i'),
    ]);
    final cache = MessageChunkCache();
    final first = _chunks([user, assistant], cache: cache);
    final second = _chunks([user, assistant], cache: cache);
    expect(second.length, first.length);
    for (var i = 0; i < first.length; i++) {
      expect(identical(second[i], first[i]), isTrue);
    }

    // A streaming append replaces the tail message: only its chunks are
    // rebuilt, and the earlier message keeps its chunk instances.
    final grown = _assistant('a0', [
      for (var i = 0; i < 61; i++) AiTextPart(text: 't$i'),
    ]);
    final third = _chunks([user, grown], cache: cache);
    expect(identical(third.first, first.first), isTrue);
    // 61 parts open one more tail slice; the earlier message is untouched.
    expect(third.length, first.length + 1);
    expect(identical(third.last, first.last), isFalse);
    expect(third.last.partEnd, greaterThan(first.last.partEnd));
  });

  test('MessageChunkCache rebuilds chunks when the turn slot moves', () {
    final user = const AiMessage(
      id: 'u0',
      role: AiRole.user,
      parts: [AiTextPart(text: 'hi')],
    );
    final assistant = _assistant('a0', [
      for (var i = 0; i < 60; i++) AiTextPart(text: 't$i'),
    ]);
    final cache = MessageChunkCache();
    final before = _chunks([user, assistant], cache: cache);
    final prepended = _chunks([
      const AiMessage(
        id: 'x',
        role: AiRole.user,
        parts: [AiTextPart(text: 'x')],
      ),
      const AiMessage(
        id: 'y',
        role: AiRole.system,
        parts: [AiTextPart(text: 'y')],
      ),
      user,
      assistant,
    ], cache: cache);
    final beforeSlices = before.where((c) => c.messageId == 'a0').toList();
    final afterSlices = prepended.where((c) => c.messageId == 'a0').toList();
    expect(afterSlices.first.turnIndex, isNot(beforeSlices.first.turnIndex));
    expect(identical(afterSlices.first, beforeSlices.first), isFalse);
    expect(afterSlices.first.partEnd, beforeSlices.first.partEnd);
  });

  test('estimateNodeHeight memoizes part text across fresh instances', () {
    // Hosts re-parse the streaming tip, so unchanged parts come back as new
    // instances: the memo must key on content, not on the instance.
    final text = 'x' * 4000;
    final first = estimateNodeHeight(AiRenderPart(AiTextPart(text: text)));
    final second = estimateNodeHeight(
      AiRenderPart(AiTextPart(text: 'x' * 4000)),
    );
    expect(second, first);
    expect(
      estimateNodeHeight(AiRenderPart(AiTextPart(text: 'x' * 8000))),
      greaterThan(first),
    );
  });

  test('legacy turn chunks preserve turn ids and message membership', () {
    final turns = buildTurns([
      const MessageEntry(
        AiMessage(
          id: 'u0',
          role: AiRole.user,
          parts: [AiTextPart(text: 'a')],
        ),
      ),
      MessageEntry(
        _assistant('a0', [
          for (var i = 0; i < 60; i++) AiTextPart(text: 't$i'),
        ]),
      ),
    ]);
    final chunks = buildTurnChunks(turns);
    expect(chunks.single.id, turns.single.id);
    expect(chunks.single.entryIds, ['u0', 'a0']);
    expect(chunks.single.messageId, isNull);
    expect(chunks.single.turnIndex, 0);
  });

  test('estimateNodeHeight scales text and flattens chains', () {
    expect(estimateNodeHeight(const AiRenderChainOfThought([])), 34);
    expect(estimateNodeHeight(const AiRenderPart(AiTextPart(text: 'x'))), 60);
    final long = estimateNodeHeight(AiRenderPart(AiTextPart(text: 'x' * 2000)));
    expect(long, greaterThan(500));
  });

  test('estimateNodeHeight treats CJK text as double-width', () {
    final latin = estimateNodeHeight(AiRenderPart(AiTextPart(text: 'x' * 200)));
    final cjk = estimateNodeHeight(AiRenderPart(AiTextPart(text: '汉' * 200)));
    expect(cjk, greaterThan(latin * 1.4));
  });

  test('estimateNodeHeight counts explicit line breaks as lines', () {
    // 300 short lines are 300 rendered lines, not 300*20/80 wrapped ones.
    final manyLines = List.filled(300, 'x' * 20).join('\n');
    final estimate = estimateNodeHeight(
      AiRenderPart(AiTextPart(text: manyLines)),
    );
    expect(estimate, greaterThan(300 * 20));
    expect(
      estimate,
      greaterThan(
        estimateNodeHeight(AiRenderPart(AiTextPart(text: 'x' * (300 * 21)))),
      ),
    );
  });

  test('an oversized text part is split into bounded fragments', () {
    final paragraphs = [
      for (var i = 0; i < 300; i++) 'Paragraph $i: ${'x' * 180}',
    ];
    final text = paragraphs.join('\n\n');
    final chunks = _chunks([
      const AiMessage(
        id: 'u0',
        role: AiRole.user,
        parts: [AiTextPart(text: 'hi')],
      ),
      _assistant('a0', [AiTextPart(text: text)]),
    ]);
    final sliced = [
      for (final c in chunks)
        if (c.messageId == 'a0') c,
    ];
    expect(sliced.length, greaterThan(5));
    for (final chunk in sliced) {
      expect(chunk.partStart, 0);
      expect(chunk.partEnd, 1);
      expect(chunk.estimate, lessThan(1500));
    }
    // Fragment offsets tile the source text exactly: no character is dropped
    // or rendered twice.
    final rebuilt = StringBuffer();
    for (final chunk in sliced) {
      final to = chunk.endOffset < 0 ? text.length : chunk.endOffset;
      rebuilt.write(text.substring(chunk.startOffset, to));
    }
    expect(rebuilt.toString(), text);
  });

  test('text fragments never cut inside a fenced code block', () {
    final code = [
      for (var i = 0; i < 400; i++) 'code line $i ${'y' * 60}',
    ].join('\n');
    final text = 'Intro paragraph\n\n```dart\n$code\n```\n\nOutro paragraph';
    final chunks = _chunks([
      const AiMessage(
        id: 'u0',
        role: AiRole.user,
        parts: [AiTextPart(text: 'hi')],
      ),
      _assistant('a0', [AiTextPart(text: text)]),
    ]);
    final sliced = [
      for (final c in chunks)
        if (c.messageId == 'a0') c,
    ];
    expect(sliced.length, greaterThan(1));
    for (final chunk in sliced) {
      final to = chunk.endOffset < 0 ? text.length : chunk.endOffset;
      final fragment = text.substring(chunk.startOffset, to);
      final fences = fragment
          .split('\n')
          .where((line) => line.trimLeft().startsWith('```'))
          .length;
      expect(
        fences.isEven,
        isTrue,
        reason: 'fragment ${chunk.id} starts or ends inside a code fence',
      );
    }
  });

  test('estimateNodeHeight does not truncate a document-sized text part', () {
    final text = [for (var i = 0; i < 2000; i++) 'line $i'].join('\n');
    final estimate = estimateNodeHeight(AiRenderPart(AiTextPart(text: text)));
    expect(estimate, greaterThan(2000 * 24));
  });
}
