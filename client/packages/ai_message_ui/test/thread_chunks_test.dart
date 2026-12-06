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
  AiToolCallFoldPredicate? shouldFold,
}) => buildEntryChunks(
  [for (final m in messages) MessageEntry(m)],
  cache: cache,
  shouldFold: shouldFold,
);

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

  // Streaming appends one token at a time to the tip message. Re-splitting it on
  // every token re-scans the whole text (O(text) per token, O(text²) over one
  // message), which regressed streaming after chunked rendering landed. The
  // cache must reuse the previous partition while the tail only grows, and
  // re-split only when the tail passes its bound or the structure changes.
  group('streaming tail reuse', () {
    List<ThreadChunk> slices(MessageChunkCache cache, String text) => [
      for (final c in _chunks([
        const AiMessage(
          id: 'u0',
          role: AiRole.user,
          parts: [AiTextPart(text: 'hi')],
        ),
        _assistant('a0', [AiTextPart(text: text)]),
      ], cache: cache))
        if (c.messageId == 'a0') c,
    ];

    String paragraphs(int n) =>
        [for (var i = 0; i < n; i++) 'Paragraph $i: ${'x' * 180}'].join('\n\n');

    /// Rebuilds the covered text from the slices; proves a reused partition
    /// still tiles the (grown) source with no gap or overlap.
    String rebuild(List<ThreadChunk> chunks, String text) {
      final buffer = StringBuffer();
      for (final chunk in chunks) {
        final to = chunk.endOffset < 0 ? text.length : chunk.endOffset;
        buffer.write(text.substring(chunk.startOffset, to));
      }
      return buffer.toString();
    }

    test('append growth below the bound reuses the partition verbatim', () {
      final cache = MessageChunkCache();
      final base = paragraphs(60); // > 10 KB, already fragmented
      final first = slices(cache, base);
      expect(first.length, greaterThan(1));

      var text = base;
      // Many small appends that together stay under the resplit bound: every
      // one must reuse the exact same chunk instances (no re-scan, no re-split).
      for (var i = 0; i < 20; i++) {
        text = '$text tok$i ';
        final next = slices(cache, text);
        expect(next.length, first.length);
        for (var k = 0; k < first.length; k++) {
          expect(
            identical(next[k], first[k]),
            isTrue,
            reason: 'append #$i re-split the message instead of reusing it',
          );
        }
      }
      expect(rebuild(first, text), text);
    });

    test('the tail is re-fragmented once it grows past the bound', () {
      final cache = MessageChunkCache();
      final base = paragraphs(60);
      final first = slices(cache, base);

      final grown = '$base\n\n${paragraphs(40)}';
      expect(
        grown.length - base.length,
        greaterThan(kChunkTailResplitChars),
      );
      final second = slices(cache, grown);
      expect(
        second.length,
        greaterThan(first.length),
        reason: 'the grown tail was never re-fragmented',
      );
      expect(rebuild(second, grown), grown);
    });

    test('a non-append edit re-splits', () {
      final cache = MessageChunkCache();
      final first = slices(cache, paragraphs(60));
      // A prefix that is not an append: the old tail is no longer a prefix.
      final edited = 'PREFIX\n\n${paragraphs(60)}';
      final second = slices(cache, edited);
      expect(identical(second.first, first.first), isFalse);
      expect(rebuild(second, edited), edited);
    });

    test('appending a new part re-splits', () {
      final cache = MessageChunkCache();
      const user = AiMessage(
        id: 'u0',
        role: AiRole.user,
        parts: [AiTextPart(text: 'hi')],
      );
      final base = paragraphs(60);
      final first = _chunks(
        [user, _assistant('a0', [AiTextPart(text: base)])],
        cache: cache,
      );
      // A trailing tool call is a structural change: the text part is no longer
      // the tail, so the reuse fast path must not fire. The last slice must now
      // cover both parts instead of claiming to end at the old text tail.
      final second = _chunks(
        [
          user,
          _assistant('a0', [
            AiTextPart(text: base),
            const AiToolCallPart(toolCallId: 't', toolName: 'Read'),
          ]),
        ],
        cache: cache,
      );
      expect(first.last.partEnd, 1);
      expect(second.last.partEnd, 2);
      expect(identical(second.last, first.last), isFalse);
    });
  });

  test('estimateNodeHeight scales text and flattens chains', () {
    expect(estimateNodeHeight(const AiRenderChainOfThought([])), 34);
    expect(estimateNodeHeight(const AiRenderPart(AiTextPart(text: 'x'))), 60);
    final long = estimateNodeHeight(AiRenderPart(AiTextPart(text: 'x' * 2000)));
    expect(long, greaterThan(500));
  });

  test('an empty text part keeps its estimated height', () {
    // A single text part takes its slice height from the fragment estimate; an
    // empty part must still reserve the paragraph slot, not collapse to 0.
    final chunks = _chunks([
      const AiMessage(
        id: 'u0',
        role: AiRole.user,
        parts: [AiTextPart(text: 'hi')],
      ),
      _assistant('a0', [const AiTextPart(text: '')]),
    ]);
    final a0 = chunks.firstWhere((c) => c.messageId == 'a0');
    expect(a0.estimate, 60);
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

  // The host renders unfolded categories (subagent / askUser / plan / task are
  // not in defaultFoldToolCallCategories) as individual tool cards, so the
  // chunker must group them the same way the renderer does. Folding everything
  // here would promise 34 px for a run that lays out hundreds of cards.
  group('host fold predicate', () {
    /// Mirrors the host: only the listed categories fold.
    bool foldsEverythingButSubagent(AiToolCallPart part) =>
        part.category != AiToolCallCategory.subagent;

    List<ThreadChunk> subagentChunks(int count) => _chunks(
      [
        const AiMessage(
          id: 'u0',
          role: AiRole.user,
          parts: [AiTextPart(text: 'hi')],
        ),
        _assistant('a0', [
          for (var i = 0; i < count; i++)
            AiToolCallPart(
              toolCallId: 't$i',
              toolName: 'Task',
              category: AiToolCallCategory.subagent,
            ),
        ]),
      ],
      shouldFold: foldsEverythingButSubagent,
    );

    test('an unfolded tool run is cut into bounded slices', () {
      final sliced = [
        for (final c in subagentChunks(120))
          if (c.messageId == 'a0') c,
      ];
      // Folding everything collapses the run into one uncuttable node.
      expect(sliced.length, greaterThan(1));
      for (final chunk in sliced) {
        expect(
          chunk.partEnd - chunk.partStart,
          lessThanOrEqualTo(kChunkTargetNodes),
          reason: 'slice ${chunk.id} mounts more nodes than one frame budgets',
        );
      }
    });

    test('an unfolded tool run is not estimated at one collapsed row', () {
      final sliced = [
        for (final c in subagentChunks(120))
          if (c.messageId == 'a0') c,
      ];
      // 34 px per node, so a full slice is far above a single collapsed row.
      expect(sliced.first.estimate, greaterThan(34));
    });

    test('a folded run still counts as one node and stays whole', () {
      final sliced = [
        for (final c in _chunks(
          [
            const AiMessage(
              id: 'u0',
              role: AiRole.user,
              parts: [AiTextPart(text: 'hi')],
            ),
            _assistant('a0', [
              for (var i = 0; i < 120; i++)
                AiToolCallPart(
                  toolCallId: 't$i',
                  toolName: 'Read',
                  category: AiToolCallCategory.read,
                ),
            ]),
          ],
          shouldFold: foldsEverythingButSubagent,
        ))
          if (c.messageId == 'a0') c,
      ];
      // The renderer folds these into one chain node, so no cut may land inside.
      expect(sliced.length, 1);
      expect(sliced.single.partStart, 0);
      expect(sliced.single.partEnd, 120);
    });

    test('the cache does not reuse chunks across fold policies', () {
      final cache = MessageChunkCache();
      const user = AiMessage(
        id: 'u0',
        role: AiRole.user,
        parts: [AiTextPart(text: 'hi')],
      );
      final message = _assistant('a0', [
        for (var i = 0; i < 120; i++)
          AiToolCallPart(
            toolCallId: 't$i',
            toolName: 'Task',
            category: AiToolCallCategory.subagent,
          ),
      ]);
      final entries = [const MessageEntry(user), MessageEntry(message)];

      final folded = [
        for (final c in buildEntryChunks(entries, cache: cache))
          if (c.messageId == 'a0') c,
      ];
      final unfolded = [
        for (final c in buildEntryChunks(
          entries,
          cache: cache,
          shouldFold: foldsEverythingButSubagent,
        ))
          if (c.messageId == 'a0') c,
      ];
      expect(folded.length, 1);
      expect(unfolded.length, greaterThan(1));
    });
  });

  // A fragment renders as its own markdown document, so a cut has to land where
  // both halves stay valid markdown *and* read the same as the source.
  group('fragment cuts preserve markdown semantics', () {
    List<ThreadChunk> sliceOf(String text) => [
      for (final c in _chunks([
        const AiMessage(
          id: 'u0',
          role: AiRole.user,
          parts: [AiTextPart(text: 'hi')],
        ),
        _assistant('a0', [AiTextPart(text: text)]),
      ]))
        if (c.messageId == 'a0') c,
    ];

    String fragmentOf(ThreadChunk chunk, String text) {
      final to = chunk.endOffset < 0 ? text.length : chunk.endOffset;
      return text.substring(chunk.startOffset, to);
    }

    test('a cut never lands inside a blockquote run', () {
      final quote = [
        for (var i = 0; i < 400; i++) '> quoted line $i ${'q' * 60}',
      ].join('\n');
      final text = 'Intro\n\n$quote\n\nOutro';
      final sliced = sliceOf(text);
      expect(sliced.length, greaterThan(1));
      for (final chunk in sliced) {
        final fragment = fragmentOf(chunk, text);
        final quoted = fragment
            .split('\n')
            .where((line) => line.trimLeft().startsWith('>'))
            .length;
        // Either the fragment carries no quote at all, or it carries whole
        // runs: a fragment that starts or ends mid-quote renders two quote
        // blocks with a gap where the source had one.
        final startsMidQuote =
            chunk.startOffset > 0 &&
            text[chunk.startOffset - 1] != '\n' ||
            (chunk.startOffset > 0 &&
                text.substring(0, chunk.startOffset).trimRight().endsWith('>'));
        expect(
          startsMidQuote,
          isFalse,
          reason: 'fragment ${chunk.id} starts inside a blockquote',
        );
        expect(
          quoted == 0 || quoted == 400,
          isTrue,
          reason:
              'fragment ${chunk.id} split the blockquote into $quoted lines',
        );
      }
    });

    // A quote's lazy continuation carries no '>' prefix, so it reads like an
    // ordinary top-level line. Cutting before it splits the quote block.
    test('a cut never lands before a quote lazy continuation', () {
      final quote = [
        for (var i = 0; i < 400; i++) '> quoted line $i ${'q' * 60}',
      ].join('\n');
      final text = 'Intro\n\n$quote\nlazy continuation ${'c' * 60}\n\nOutro';
      final sliced = sliceOf(text);
      for (final chunk in sliced) {
        if (chunk.startOffset == 0) continue;
        final before = text.substring(0, chunk.startOffset).trimRight();
        final fragment = fragmentOf(chunk, text);
        if (!fragment.startsWith('lazy continuation')) continue;
        expect(
          before.endsWith('>') || before.endsWith('\n\n'),
          isTrue,
          reason:
              'fragment ${chunk.id} starts at a lazy continuation of the '
              'quote above it, splitting one quote block into two',
        );
      }
    });

    test('a cut never separates a setext heading from its underline', () {
      final body = [
        for (var i = 0; i < 400; i++) 'paragraph $i ${'p' * 60}',
      ].join('\n\n');
      final text = '$body\n\nHeading text\n=============\n\nMore';
      final sliced = sliceOf(text);
      expect(sliced.length, greaterThan(1));
      for (final chunk in sliced) {
        final fragment = fragmentOf(chunk, text);
        final lines = fragment.split('\n');
        for (var i = 0; i < lines.length; i++) {
          final isUnderline =
              RegExp(r'^(=+|-+)\s*$').hasMatch(lines[i]) && i == 0;
          expect(
            isUnderline,
            isFalse,
            reason:
                'fragment ${chunk.id} starts with a setext underline, so the '
                'heading above it became a paragraph and the underline a rule',
          );
        }
      }
    });

    test('a text part with reference definitions is never fragmented', () {
      final body = [
        for (var i = 0; i < 400; i++) 'paragraph $i ${'p' * 60}',
      ].join('\n\n');
      // A definition in one fragment is invisible to a use in another, so the
      // link would render as literal text.
      final text = '[ref]: https://example.com\n\n$body\n\nSee [it][ref].';
      final sliced = sliceOf(text);
      expect(
        sliced.length,
        1,
        reason: 'reference definitions were separated from their uses',
      );
    });

    // `_textFragments` / `_estimatePartHeight` memoize on `messagePartIdentity`,
    // which for a text part is only `length:hashCode`. Two different texts can
    // share that digest, and the second text is then handed the first text's
    // fragment boundaries.
    //
    // The damage is not lost content — neighbouring boundaries stay contiguous,
    // so the slices still tile the text — but the cut lands mid-line instead of
    // at a markdown block boundary, which is exactly what the cut rules exist
    // to prevent.
    test('colliding digests do not cut mid-line', () {
      const total = 7000;
      // Same-length texts whose newline positions vary, so the line structure
      // differs: equal structure would give both texts identical boundaries and
      // the test would pass even with a broken memo.
      String build(int seed) {
        final buffer = StringBuffer();
        var state = seed * 2654435761 + 12345;
        while (buffer.length < total) {
          state = (state * 1103515245 + 12345) & 0x7fffffff;
          final run = 40 + state % 120;
          for (var k = 0; k < run && buffer.length < total; k++) {
            buffer.write('x');
          }
          if (buffer.length < total) buffer.write('\n');
        }
        final text = buffer.toString();
        return text.length > total ? text.substring(0, total) : text;
      }

      int newlinesOf(String s) => '\n'.allMatches(s).length;

      // Find a colliding pair in-process: `String.hashCode` is not stable
      // across runs, so a hard-coded pair would silently stop testing anything.
      final byHash = <int, String>{};
      String? a;
      String? b;
      for (var i = 0; i < 60000 && b == null; i++) {
        final text = build(i);
        final previous = byHash[text.hashCode];
        if (previous != null &&
            previous != text &&
            newlinesOf(previous) != newlinesOf(text)) {
          a = previous;
          b = text;
        } else {
          byHash[text.hashCode] = text;
        }
      }
      expect(b, isNotNull, reason: 'no colliding fixture found');
      expect(
        messagePartIdentity(AiTextPart(text: a!)),
        messagePartIdentity(AiTextPart(text: b!)),
        reason: 'fixture digests must collide',
      );

      // Slice A first so the process-global fragment memo holds A's boundaries
      // under the shared digest, then slice B.
      sliceOf(a!);
      for (final chunk in sliceOf(b!)) {
        if (chunk.startOffset == 0) continue;
        expect(
          b[chunk.startOffset - 1],
          '\n',
          reason: 'slice ${chunk.id} starts mid-line: the memo served '
              'boundaries from a colliding text',
        );
      }
    });
  });

  // The viewport already built the turns and entry map this frame; passing them
  // in must produce exactly the same chunks as letting the function rebuild
  // them, or the optimization would change slicing.
  test('precomputed turns and entry map produce identical chunks', () {
    final entries = <TranscriptEntry>[
      const MessageEntry(
        AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'hi')]),
      ),
      MessageEntry(_assistant('a0', _cycleParts(8))),
      const MessageEntry(
        AiMessage(id: 'u1', role: AiRole.user, parts: [AiTextPart(text: 'yo')]),
      ),
      MessageEntry(_assistant('a1', [for (var i = 0; i < 40; i++) AiTextPart(text: 't$i')])),
    ];
    final expected = buildEntryChunks(entries);
    final turns = buildTurns(entries);
    final byId = {for (final e in entries) e.id: e};
    final actual = buildEntryChunks(entries, turns: turns, entryById: byId);
    expect(
      actual.map((c) => '${c.id}:${c.partStart}-${c.partEnd}'
          '@${c.startOffset},${c.endOffset}').toList(),
      expected.map((c) => '${c.id}:${c.partStart}-${c.partEnd}'
          '@${c.startOffset},${c.endOffset}').toList(),
    );
  });
}
