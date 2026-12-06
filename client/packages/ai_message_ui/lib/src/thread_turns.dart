import 'package:ai_message_core/ai_message_core.dart';

import 'part_grouping.dart';
import 'part_range.dart';
import 'tool_call_fold_scope.dart';

export 'package:ai_message_core/ai_message_core.dart' show messageContentIdentity;

class ThreadTurn {
  const ThreadTurn({required this.id, required this.entryIds});
  final String id;
  final List<String> entryIds;
}

/// Group transcript entries into virtualized turns.
///
/// A turn starts at a user [MessageEntry] or at any [BlockEntry]. Assistant and
/// system messages attach to the turn above them; a block never merges into a
/// neighboring turn, so process chrome is always its own measurable block.
List<ThreadTurn> buildTurns(List<TranscriptEntry> entries) {
  if (entries.isEmpty) return const [];
  final turns = <ThreadTurn>[];
  for (final entry in entries) {
    final opensTurn =
        entry is BlockEntry ||
        (entry is MessageEntry && entry.message.role == AiRole.user);
    if (opensTurn || turns.isEmpty) {
      turns.add(ThreadTurn(id: entry.id, entryIds: [entry.id]));
    } else {
      final last = turns.removeLast();
      turns.add(
        ThreadTurn(id: last.id, entryIds: [...last.entryIds, entry.id]),
      );
    }
  }
  return turns;
}

/// Content fingerprint for a single entry.
///
/// Message entries reuse [messageContentIdentity]; block entries use their host
/// supplied [BlockEntry.identity] (empty when static).
String entryContentIdentity(TranscriptEntry entry) => switch (entry) {
  MessageEntry(:final message) => 'm:${messageContentIdentity(message)}',
  BlockEntry(:final kind, :final identity) => 'b:$kind:${identity ?? ''}',
};

String turnContentIdentity(
  ThreadTurn turn,
  List<TranscriptEntry> entries, {
  /// Entry lookup the caller already holds (the viewport keeps `_entryById`).
  /// Passing it skips an O(entries) map rebuild here; this runs per changed
  /// turn — the streaming tip — on every token.
  Map<String, TranscriptEntry>? entryById,
}) {
  final byId = entryById ?? {for (final e in entries) e.id: e};
  final buf = StringBuffer(turn.id);
  for (final id in turn.entryIds) {
    final entry = byId[id];
    buf.write('|');
    buf.write(entry == null ? 'missing:$id' : entryContentIdentity(entry));
  }
  return buf.toString();
}

/// Nodes per slice.
///
/// A slice's content is built, laid out and painted for the first time on the
/// frame it enters the window, so this number is really a per-frame cost cap:
/// ~12 rich nodes stay well under one frame's build budget even in debug,
/// where a 24-node slice measured 20-36 ms.
const int kChunkTargetNodes = 12;

/// Estimated height a slice may reach before it is cut.
///
/// Kept near one viewport height: a large slice that lands on screen in one
/// frame is exactly the jank this splitting exists to avoid.
const double kChunkTargetHeight = 800;

/// Estimated height one fragment of an oversized text part may reach.
///
/// Text parts are the only parts a slice can cut through, so a part that
/// renders thousands of pixels tall (agent transcripts routinely embed whole
/// documents in one text part) is split at blank lines into fragments of about
/// this height. Kept below [kChunkTargetHeight] so a fragment plus the next
/// part still fits one slice.
const double kChunkTextFragmentHeight = 500;

/// How far the streaming tail text may grow (in characters) before the message
/// is re-split.
///
/// Streaming appends one token at a time to the tip message. Re-splitting it on
/// every token re-scans the whole text (fragment boundaries, height estimate),
/// which is O(text) per token and O(text²) over one streamed message — the
/// regression that made long agent output feel heavier than before chunking.
/// Instead the previous partition is reused while the tail only grows; the tail
/// slice's content keeps growing, and a fresh split (which re-fragments it) runs
/// only once every this many appended characters. Kept near one fragment so the
/// reused tail slice stays about one screen tall and its estimate stays close.
const int kChunkTailResplitChars = 2048;

/// Virtual viewport item: a whole turn (legacy) or a node-aligned slice of one
/// assistant message. Extends [ThreadTurn] so height/keep-alive utilities keep
/// working on `List<ThreadChunk>` (Dart generic covariance).
final class ThreadChunk extends ThreadTurn {
  ThreadChunk({
    required String id,
    required List<String> entryIds,
    required this.turnId,
    required this.turnIndex,
    this.messageId,
    this.partStart = 0,
    this.partEnd = 0,
    this.startOffset = 0,
    this.endOffset = -1,
    this.estimate = 0,
  }) : super(id: id, entryIds: entryIds);

  final String turnId;
  final int turnIndex;

  /// Null in legacy mode (the chunk spans [entryIds]); set in chunked mode.
  final String? messageId;
  final int partStart;
  final int partEnd;

  /// Character offsets inside an oversized text part, see [AiPartRange].
  final int startOffset;
  final int endOffset;

  /// Estimated height used until the chunk is measured (0 → host estimate).
  final double estimate;

  AiPartRange get partRange => AiPartRange(
        start: partStart,
        end: partEnd,
        startOffset: startOffset,
        endOffset: endOffset,
      );
}

List<ThreadChunk> buildTurnChunks(List<ThreadTurn> turns) => [
      for (var i = 0; i < turns.length; i++)
        ThreadChunk(
          id: turns[i].id,
          entryIds: turns[i].entryIds,
          turnId: turns[i].id,
          turnIndex: i,
        ),
    ];

/// Slices every assistant [MessageEntry] into node-aligned chunks.
///
/// A [BlockEntry] is never sliced: it is its own turn, so it becomes exactly
/// one chunk.
///
/// [turns] and [entryById] let a caller that already computed them (the
/// viewport's `_rebuildTurns`) skip rebuilding them here — this runs on every
/// streamed token, so the two O(entries) passes would otherwise be paid twice.
List<ThreadChunk> buildEntryChunks(
  List<TranscriptEntry> entries, {
  int targetNodes = kChunkTargetNodes,
  MessageChunkCache? cache,
  AiToolCallFoldPredicate? shouldFold,
  List<ThreadTurn>? turns,
  Map<String, TranscriptEntry>? entryById,
}) {
  final resolvedTurns = turns ?? buildTurns(entries);
  final byId = entryById ?? {for (final e in entries) e.id: e};
  final active = cache ?? MessageChunkCache(targetNodes: targetNodes);
  final out = <ThreadChunk>[];
  for (var t = 0; t < resolvedTurns.length; t++) {
    for (final id in resolvedTurns[t].entryIds) {
      final entry = byId[id];
      if (entry == null) continue;
      if (entry is MessageEntry) {
        out.addAll(
          active.chunksFor(
            resolvedTurns[t],
            t,
            entry.message,
            shouldFold: shouldFold,
          ),
        );
      } else {
        out.add(
          ThreadChunk(
            id: entry.id,
            entryIds: [entry.id],
            turnId: resolvedTurns[t].id,
            turnIndex: t,
          ),
        );
      }
    }
  }
  active.retainOnly(
    byId.values.whereType<MessageEntry>().map((e) => e.id),
  );
  return out;
}

/// Reuses the chunks of messages whose content did not change.
///
/// Hosts call the viewport on every streamed token. Re-splitting the whole
/// session each time costs O(all parts + all text) per token, which shows up as
/// sluggish streaming in long sessions. [AiMessage] is immutable and its parts
/// are immutable value objects, so an identical message instance in the same
/// turn slot always yields the same chunks — including the estimates, which
/// only depend on the text.
///
/// Reuse is keyed on the message *instance*, so hosts must treat
/// [AiMessage.parts] as deep-immutable: mutate a part in place and the cache
/// keeps serving the stale chunks.
class MessageChunkCache {
  MessageChunkCache({this.targetNodes = kChunkTargetNodes});

  final int targetNodes;
  final Map<String, _MessageChunks> _byMessageId = {};

  List<ThreadChunk> chunksFor(
    ThreadTurn turn,
    int turnIndex,
    AiMessage message, {
    AiToolCallFoldPredicate? shouldFold,
  }) {
    final prev = _byMessageId[message.id];
    if (prev != null &&
        prev.turnId == turn.id &&
        prev.turnIndex == turnIndex &&
        prev.targetNodes == targetNodes &&
        identical(prev.shouldFold, shouldFold)) {
      if (identical(prev.message, message)) return prev.chunks;
      // Streaming appends grow only the tip text part. Reuse the previous
      // partition instead of re-splitting the whole (possibly huge) message on
      // every token; see [kChunkTailResplitChars].
      if (_reuseGrowingTail(prev, message)) {
        _byMessageId[message.id] = _MessageChunks(
          message: message,
          turnId: turn.id,
          turnIndex: turnIndex,
          targetNodes: targetNodes,
          shouldFold: shouldFold,
          chunks: prev.chunks,
          splitTailLength: prev.splitTailLength,
        );
        return prev.chunks;
      }
    }
    final chunks = _chunksForMessage(
      turn,
      turnIndex,
      message,
      targetNodes,
      shouldFold,
    );
    _byMessageId[message.id] = _MessageChunks(
      message: message,
      turnId: turn.id,
      turnIndex: turnIndex,
      targetNodes: targetNodes,
      shouldFold: shouldFold,
      chunks: chunks,
      splitTailLength: _tailTextLength(message),
    );
    return chunks;
  }

  /// Whether [message] is [prev]'s message grown by appending to its trailing
  /// text part, and not yet far enough past the last split to need re-fragmenting.
  ///
  /// Every part before the last must be unchanged by content (hosts re-parse the
  /// live turn, so unchanged parts come back as new instances), and the last
  /// text part must extend the previous one by a prefix append. Under those
  /// conditions the previous partition is still valid — it tiles the same parts
  /// and the tail slice's start offset is still a markdown boundary — so it can
  /// be reused verbatim while only the tail slice's content grows.
  bool _reuseGrowingTail(_MessageChunks prev, AiMessage message) {
    final oldParts = prev.message.parts;
    final newParts = message.parts;
    final n = newParts.length;
    if (n == 0 || oldParts.length != n) return false;
    for (var i = 0; i < n - 1; i++) {
      final a = oldParts[i];
      final b = newParts[i];
      if (identical(a, b)) continue;
      if (messagePartIdentity(a) != messagePartIdentity(b)) return false;
    }
    final oldLast = oldParts[n - 1];
    final newLast = newParts[n - 1];
    if (oldLast is! AiTextPart || newLast is! AiTextPart) return false;
    if (newLast.text.length < oldLast.text.length) return false;
    if (newLast.text.length - prev.splitTailLength > kChunkTailResplitChars) {
      return false;
    }
    return newLast.text.startsWith(oldLast.text);
  }

  int _tailTextLength(AiMessage message) {
    if (message.parts.isEmpty) return 0;
    final last = message.parts.last;
    return last is AiTextPart ? last.text.length : 0;
  }

  void retainOnly(Iterable<String> entryIds) {
    final live = entryIds.toSet();
    _byMessageId.removeWhere((id, _) => !live.contains(id));
  }

  void clear() => _byMessageId.clear();
}

class _MessageChunks {
  const _MessageChunks({
    required this.message,
    required this.turnId,
    required this.turnIndex,
    required this.targetNodes,
    required this.shouldFold,
    required this.chunks,
    required this.splitTailLength,
  });

  final AiMessage message;
  final String turnId;
  final int turnIndex;
  final int targetNodes;

  /// The fold policy the chunks were built with. A policy change moves node
  /// boundaries, so reuse across policies would serve chunks the renderer no
  /// longer groups that way.
  final AiToolCallFoldPredicate? shouldFold;
  final List<ThreadChunk> chunks;

  /// Length of the trailing text part when [chunks] was last computed. Bounds
  /// how far the streaming tail may grow before a fresh split (see
  /// [kChunkTailResplitChars]).
  final int splitTailLength;
}

/// One cuttable unit of a message: a render node, or a fragment of an
/// oversized text part.
class _ChunkUnit {
  const _ChunkUnit({
    required this.partStart,
    required this.partEnd,
    this.startOffset = 0,
    this.endOffset = -1,
    required this.estimate,
    required this.canStartChunk,
  });

  /// Index of the first covered part.
  final int partStart;

  /// Index after the last covered part.
  final int partEnd;

  /// Characters skipped in `parts[partStart]` (text parts only).
  final int startOffset;

  /// Characters kept in `parts[partEnd - 1]`; `-1` keeps the whole part.
  final int endOffset;

  final double estimate;

  /// Whether a slice may begin with this unit. A following slice never starts
  /// with a chain-of-thought / tool group, so leading chrome stays text.
  final bool canStartChunk;
}

List<ThreadChunk> _chunksForMessage(
  ThreadTurn turn,
  int turnIndex,
  AiMessage message,
  int targetNodes,
  AiToolCallFoldPredicate? shouldFold,
) {
  final parts = message.parts;
  ThreadChunk chunkOf(AiPartRange range, double estimate) {
    final startsMessage =
        range.start == 0 && range.startOffset == 0;
    return ThreadChunk(
      id: startsMessage
          ? '${turn.id}/${message.id}'
          : '${turn.id}/${message.id}#${range.start}'
              '${range.startOffset == 0 ? '' : '+${range.startOffset}'}',
      entryIds: [message.id],
      turnId: turn.id,
      turnIndex: turnIndex,
      messageId: message.id,
      partStart: range.start,
      partEnd: range.end,
      startOffset: range.startOffset,
      endOffset: range.endOffset,
      estimate: estimate,
    );
  }

  if (message.role != AiRole.assistant || parts.isEmpty) {
    return [chunkOf(AiPartRange(start: 0, end: parts.length), 0)];
  }
  final units = _messageUnits(parts, shouldFold);
  if (units.length <= 1) {
    final height = units.fold<double>(0, (sum, u) => sum + u.estimate);
    return [chunkOf(_spanUnits(units.first, units.last), height)];
  }
  final target = targetNodes < 1 ? 1 : targetNodes;
  final chunks = <ThreadChunk>[];
  var first = 0;
  var nodeCount = 0;
  var height = 0.0;
  for (var i = 0; i < units.length; i++) {
    final unit = units[i];
    nodeCount++;
    height += unit.estimate;
    final isLast = i == units.length - 1;
    final canCut = !isLast && units[i + 1].canStartChunk;
    if (canCut && (nodeCount >= target || height >= kChunkTargetHeight)) {
      chunks.add(chunkOf(_spanUnits(units[first], unit), height));
      first = i + 1;
      nodeCount = 0;
      height = 0;
    }
  }
  if (first < units.length) {
    chunks.add(
      chunkOf(_spanUnits(units[first], units.last), height),
    );
  }
  return chunks;
}

AiPartRange _spanUnits(_ChunkUnit first, _ChunkUnit last) => AiPartRange(
      start: first.partStart,
      end: last.partEnd,
      startOffset: first.startOffset,
      endOffset: last.endOffset,
    );

/// Flattens render nodes into cuttable units, fragmenting oversized text parts
/// at markdown block boundaries.
///
/// [shouldFold] must be the host's [AiToolCallFoldScope] predicate: node
/// boundaries, estimates and cuttability all follow from how the renderer
/// groups the parts, so grouping differently here would cut inside a node the
/// renderer draws as one card and promise a collapsed-row height for a run it
/// lays out as many.
List<_ChunkUnit> _messageUnits(
  List<AiMessagePart> parts,
  AiToolCallFoldPredicate? shouldFold,
) {
  final units = <_ChunkUnit>[];
  var partCursor = 0;
  for (final node in groupMessageParts(parts, shouldFold: shouldFold)) {
    final partStart = partCursor;
    partCursor += node.partCount;
    final part = node is AiRenderPart ? node.part : null;
    if (part is AiTextPart) {
      final fragments = _textFragments(part);
      if (fragments.length > 1) {
        for (final fragment in fragments) {
          units.add(
            _ChunkUnit(
              partStart: partStart,
              partEnd: partCursor,
              startOffset: fragment.from,
              endOffset:
                  fragment.to >= part.text.length ? -1 : fragment.to,
              estimate: fragment.height,
              canStartChunk: true,
            ),
          );
        }
        continue;
      }
      // One fragment: reuse the height `_textFragments` already computed rather
      // than re-estimating the whole text through [estimateNodeHeight], which
      // would scan the text a second time on every streamed token.
      units.add(
        _ChunkUnit(
          partStart: partStart,
          partEnd: partCursor,
          estimate: fragments.single.height,
          canStartChunk: true,
        ),
      );
      continue;
    }
    units.add(
      _ChunkUnit(
        partStart: partStart,
        partEnd: partCursor,
        estimate: estimateNodeHeight(node),
        canStartChunk: node is AiRenderPart,
      ),
    );
  }
  return units;
}

/// Splits an oversized text part into fragments of about
/// [kChunkTextFragmentHeight], memoized by content.
///
/// The tip message is re-split on every streamed token; without the memo every
/// unchanged text part of that message re-scans its whole text (and re-tallies
/// every fragment) for each token.
///
/// The digest is only `length:hashCode`, so two different texts can share it
/// (same-length `String.hashCode` collisions are cheap to find). A collision
/// hands the second text the first text's boundaries, which cut it mid-line —
/// exactly what the cut rules exist to prevent. The entry therefore keeps the
/// text it was built from and recomputes on a mismatch.
List<_TextFragment> _textFragments(AiTextPart part) {
  final key = messagePartIdentity(part);
  final cached = _textFragmentMemo[key];
  if (cached != null && cached.text == part.text) return cached.fragments;
  final fragments = _computeTextFragments(part.text);
  if (_textFragmentMemo.length >= _textFragmentMemoLimit) {
    _textFragmentMemo.clear();
  }
  _textFragmentMemo[key] = _MemoizedFragments(part.text, fragments);
  return fragments;
}

final Map<String, _MemoizedFragments> _textFragmentMemo = {};
const int _textFragmentMemoLimit = 2048;

/// Fragment boundaries together with the text they were computed from.
class _MemoizedFragments {
  const _MemoizedFragments(this.text, this.fragments);

  final String text;
  final List<_TextFragment> fragments;
}

class _TextFragment {
  const _TextFragment(this.from, this.to, this.height);

  final int from;
  final int to;
  final double height;
}

/// A setext heading underline: only `=` or `-`, nothing else on the line.
final RegExp _setextUnderline = RegExp(r'^\s{0,3}(=+|-+)\s*$');

/// A link reference definition, e.g. `[ref]: https://example.com`.
///
/// Anchored to the line start with at most three leading spaces, matching
/// CommonMark; a `[label]:` inside a paragraph or a code block is not one.
final RegExp _referenceDefinition = RegExp(
  r'^[ ]{0,3}\[[^\]\n]+\]:',
  multiLine: true,
);

/// Whether [text] declares any link reference definition.
///
/// Definitions are document-scoped, so a fragment boundary anywhere in such a
/// part can separate a definition from a use in another fragment.
bool _hasReferenceDefinition(String text) =>
    _referenceDefinition.hasMatch(text);

/// Splits [text] into fragments of about [kChunkTextFragmentHeight].
///
/// Cuts prefer blank lines (top-level markdown block boundaries) and fall back
/// to unindented line starts when one block is taller than the target (long
/// bullet lists, agents writing one paragraph per file). A fragment renders as
/// its own markdown document, so a cut may only land where both halves stay
/// valid markdown *and* read the same as the source:
///
/// * Lines inside fenced code blocks are never cut: both halves would end up
///   with unbalanced delimiters. A single fence taller than the target
///   therefore stays whole.
/// * Table rows are never fragment starts: half a table degrades to paragraphs.
/// * Blockquote lines are never cut: one quote block would render as two with
///   a gap between them.
/// * A setext underline (`===` / `---`) is never a fragment start: separated
///   from its heading text it becomes a rule under a paragraph.
/// * A text part carrying reference definitions (`[id]: url`) is never
///   fragmented at all: a definition in one fragment is invisible to a use in
///   another, so the link would render as literal text.
List<_TextFragment> _computeTextFragments(String text) {
  // Empty text still renders a paragraph slot, so keep the real estimate
  // ([_estimateTextHeight] returns 60) rather than 0 — a single-fragment text
  // unit takes its height straight from here.
  if (text.isEmpty) return [_TextFragment(0, 0, _estimateTextHeight(text))];
  final wholeHeight = _estimateTextHeight(text);
  if (wholeHeight <= kChunkTextFragmentHeight) {
    return [_TextFragment(0, text.length, wholeHeight)];
  }
  // Reference definitions are document-scoped, so any cut can separate one
  // from its uses. Keep the whole part rather than guess.
  if (_hasReferenceDefinition(text)) {
    return [_TextFragment(0, text.length, wholeHeight)];
  }
  // Per-line metadata: height and whether a slice may start here.
  final lineStarts = <int>[];
  final lineHeights = <double>[];
  final lineCuttable = <bool>[];
  final lineStrong = <bool>[];
  var inFence = false;
  var previousBlank = false;
  // A quote's lazy continuation carries no '>' prefix, so it reads like an
  // ordinary top-level line. Track the run: every line after a quote line up to
  // the next blank line still belongs to the same blockquote, and cutting
  // before one would split one quote block into two.
  var inQuoteRun = false;
  var pos = 0;
  while (pos <= text.length) {
    final newline = text.indexOf('\n', pos);
    final lineEnd = newline < 0 ? text.length : newline;
    final line = text.substring(pos, lineEnd);
    final trimmed = line.trimLeft();
    final isFence = trimmed.startsWith('```') || trimmed.startsWith('~~~');
    final topLevel = !line.startsWith(' ') && !line.startsWith('\t');
    final isTableRow = trimmed.startsWith('|');
    final isQuoteLine = trimmed.startsWith('>');
    final isSetextUnderline = _setextUnderline.hasMatch(line);
    final cuttable =
        !inFence &&
        (isFence || topLevel) &&
        !isTableRow &&
        !isQuoteLine &&
        !isSetextUnderline &&
        !inQuoteRun;
    lineStarts.add(pos);
    lineHeights.add(_estimateLineHeight(line));
    lineCuttable.add(cuttable);
    lineStrong.add(cuttable && previousBlank);
    if (isFence) {
      inFence = !inFence;
      previousBlank = false;
    } else if (!inFence) {
      previousBlank = trimmed.isEmpty;
    } else {
      previousBlank = false;
    }
    // A blank line ends the quote; a '>' line keeps it going.
    if (isQuoteLine) {
      inQuoteRun = true;
    } else if (trimmed.isEmpty || inFence) {
      inQuoteRun = false;
    }
    if (newline < 0) break;
    pos = newline + 1;
  }

  // Pack whole markdown blocks first: a cut at a blank line reads exactly like
  // the source document.
  final blocks = <(int, int)>[];
  var blockStart = 0;
  var height = 0.0;
  for (var i = 0; i < lineStarts.length; i++) {
    height += lineHeights[i];
    final isLast = i == lineStarts.length - 1;
    final nextStrong = !isLast && lineStrong[i + 1];
    if (nextStrong && height >= kChunkTextFragmentHeight) {
      blocks.add((blockStart, i + 1));
      blockStart = i + 1;
      height = 0;
    }
  }
  if (blockStart < lineStarts.length) {
    blocks.add((blockStart, lineStarts.length));
  }

  // Subdivide a block that alone exceeds the target, at unindented lines.
  final out = <(int, int)>[];
  for (final (blockFrom, blockTo) in blocks) {
    var blockHeight = 0.0;
    for (var i = blockFrom; i < blockTo; i++) {
      blockHeight += lineHeights[i];
    }
    if (blockHeight <= kChunkTextFragmentHeight * 1.5) {
      out.add((blockFrom, blockTo));
      continue;
    }
    var fragmentFrom = blockFrom;
    var fragmentHeight = 0.0;
    for (var i = blockFrom; i < blockTo; i++) {
      fragmentHeight += lineHeights[i];
      final isLast = i == blockTo - 1;
      final canSplit = !isLast && lineCuttable[i + 1];
      if (canSplit && fragmentHeight >= kChunkTextFragmentHeight) {
        out.add((fragmentFrom, i + 1));
        fragmentFrom = i + 1;
        fragmentHeight = 0;
      }
    }
    if (fragmentFrom < blockTo) out.add((fragmentFrom, blockTo));
  }

  int offsetOf(int lineIndex) =>
      lineIndex >= lineStarts.length ? text.length : lineStarts[lineIndex];
  double heightOf(int fromLine, int toLine) {
    var sum = 0.0;
    for (var i = fromLine; i < toLine; i++) {
      sum += lineHeights[i];
    }
    return sum;
  }

  return [
    for (final (from, to) in out)
      if (offsetOf(from) < offsetOf(to))
        _TextFragment(offsetOf(from), offsetOf(to), heightOf(from, to)),
  ];
}

/// Height of one rendered line, matching [_estimateTextHeight]'s per-line cost.
double _estimateLineHeight(String line) {
  const columns = 80;
  var lineColumns = 0;
  for (final unit in line.codeUnits) {
    lineColumns += unit >= 0x2E80 ? 2 : 1;
  }
  return 24.0 * (lineColumns <= 0 ? 1 : (lineColumns + columns - 1) ~/ columns);
}

double estimateNodeHeight(AiRenderNode node) => switch (node) {
      AiRenderChainOfThought() ||
      AiRenderToolGroup() ||
      AiRenderReasoningGroup() =>
        34,
      AiRenderPart(:final part) => _estimatePartHeight(part),
    };

/// Height memo keyed by part content.
///
/// The tip message is re-split on every streamed token. Keying on the part
/// digest (not the instance) keeps unchanged parts from re-scanning their text
/// even when the host hands back fresh instances.
///
/// As in [_textFragments], the digest is only `length:hashCode`, so a collision
/// would serve another text's height and shift the layout. Only text parts
/// depend on content, so the entry records the text and recomputes on a
/// mismatch.
final Map<String, _MemoizedHeight> _partHeightMemo = {};
const int _partHeightMemoLimit = 4096;

double _estimatePartHeight(AiMessagePart part) {
  final key = messagePartIdentity(part);
  final cached = _partHeightMemo[key];
  if (cached != null && cached.text == _heightKeyText(part)) return cached.height;
  final height = switch (part) {
    AiTextPart(:final text) => _estimateTextHeight(text),
    _ => 34.0,
  };
  if (_partHeightMemo.length >= _partHeightMemoLimit) _partHeightMemo.clear();
  _partHeightMemo[key] = _MemoizedHeight(_heightKeyText(part), height);
  return height;
}

/// The text a memoized height depends on; null for parts whose height is
/// constant, so any collision between them is harmless.
String? _heightKeyText(AiMessagePart part) =>
    part is AiTextPart ? part.text : null;

/// A memoized height together with the text it was computed from.
class _MemoizedHeight {
  const _MemoizedHeight(this.text, this.height);

  final String? text;
  final double height;
}

/// Rough rendered height of the node's text before it can be measured.
///
/// The line budget is expressed in half-width columns: a CJK glyph takes two
/// columns, so Chinese prose fits roughly half as many characters per line as
/// latin text. Guessing from raw length alone underestimates CJK bodies by
/// 2-3x, and every underestimated slice above the viewport is a jump of that
/// size the moment it is measured.
///
/// Explicit line breaks are counted per line. Agent transcripts are full of
/// short lines (command output, file listings, list items): wrapping a whole
/// body at [columns] per line can halve the real line count, and an
/// underestimated tail slice makes a cold open mount and measure slice after
/// slice while the extent keeps shifting.
double _estimateTextHeight(String text) {
  if (text.isEmpty) return 60;
  const columns = 80;
  var lines = 0;
  var lineColumns = 0;
  for (final unit in text.codeUnits) {
    if (unit == 0x0A) {
      lines += lineColumns <= 0 ? 1 : (lineColumns + columns - 1) ~/ columns;
      lineColumns = 0;
      continue;
    }
    lineColumns += unit >= 0x2E80 ? 2 : 1;
  }
  lines += lineColumns <= 0 ? 1 : (lineColumns + columns - 1) ~/ columns;
  // No practical ceiling: this estimate decides how the viewport places an
  // unmeasured slice, and clamping it low turns a 70k-px document-sized part
  // into a 12k-px promise the layout then breaks by 60k px.
  return (30 + lines * 24).clamp(60, 200000).toDouble();
}

List<ThreadTurn> reuseTurnsIfSameMembership({
  required List<ThreadTurn> previous,
  required List<TranscriptEntry> entries,
}) {
  final next = buildTurns(entries);
  if (previous.length != next.length) return next;
  for (var i = 0; i < next.length; i++) {
    if (previous[i].id != next[i].id) return next;
    final a = previous[i].entryIds;
    final b = next[i].entryIds;
    if (a.length != b.length) return next;
    for (var j = 0; j < a.length; j++) {
      if (a[j] != b[j]) return next;
    }
  }
  return previous;
}
