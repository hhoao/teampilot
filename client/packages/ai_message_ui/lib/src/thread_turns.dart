import 'package:ai_message_core/ai_message_core.dart';

import 'part_grouping.dart';
import 'part_range.dart';

export 'package:ai_message_core/ai_message_core.dart' show messageContentIdentity;

class ThreadTurn {
  const ThreadTurn({required this.id, required this.messageIds});
  final String id;
  final List<String> messageIds;
}

List<ThreadTurn> buildTurns(List<AiMessage> messages) {
  if (messages.isEmpty) return const [];
  final turns = <ThreadTurn>[];
  for (final m in messages) {
    if (m.role == AiRole.user || turns.isEmpty) {
      turns.add(ThreadTurn(id: m.id, messageIds: [m.id]));
    } else {
      final last = turns.removeLast();
      turns.add(
        ThreadTurn(id: last.id, messageIds: [...last.messageIds, m.id]),
      );
    }
  }
  return turns;
}

String turnContentIdentity(ThreadTurn turn, List<AiMessage> messages) {
  final byId = {for (final m in messages) m.id: m};
  final buf = StringBuffer(turn.id);
  for (final id in turn.messageIds) {
    final m = byId[id];
    buf.write('|');
    buf.write(m == null ? 'missing:$id' : messageContentIdentity(m));
  }
  return buf.toString();
}

const int kChunkTargetNodes = 24;

/// Estimated height a slice may reach before it is cut (roughly half a screen).
const double kChunkTargetHeight = 1400;

/// Virtual viewport item: a whole turn (legacy) or a node-aligned slice of one
/// assistant message. Extends [ThreadTurn] so height/keep-alive utilities keep
/// working on `List<ThreadChunk>` (Dart generic covariance).
final class ThreadChunk extends ThreadTurn {
  ThreadChunk({
    required String id,
    required List<String> messageIds,
    required this.turnId,
    required this.turnIndex,
    this.messageId,
    this.partStart = 0,
    this.partEnd = 0,
    this.estimate = 0,
  }) : super(id: id, messageIds: messageIds);

  final String turnId;
  final int turnIndex;

  /// Null in legacy mode (the chunk spans [messageIds]); set in chunked mode.
  final String? messageId;
  final int partStart;
  final int partEnd;

  /// Estimated height used until the chunk is measured (0 → host estimate).
  final double estimate;

  AiPartRange get partRange => AiPartRange(start: partStart, end: partEnd);
}

List<ThreadChunk> buildTurnChunks(List<ThreadTurn> turns) => [
      for (var i = 0; i < turns.length; i++)
        ThreadChunk(
          id: turns[i].id,
          messageIds: turns[i].messageIds,
          turnId: turns[i].id,
          turnIndex: i,
        ),
    ];

List<ThreadChunk> buildMessageChunks(
  List<AiMessage> messages, {
  int targetNodes = kChunkTargetNodes,
}) {
  final turns = buildTurns(messages);
  final byId = {for (final m in messages) m.id: m};
  final out = <ThreadChunk>[];
  for (var t = 0; t < turns.length; t++) {
    for (final id in turns[t].messageIds) {
      final message = byId[id];
      if (message == null) continue;
      out.addAll(_chunksForMessage(turns[t], t, message, targetNodes));
    }
  }
  return out;
}

List<ThreadChunk> _chunksForMessage(
  ThreadTurn turn,
  int turnIndex,
  AiMessage message,
  int targetNodes,
) {
  final parts = message.parts;
  ThreadChunk whole(AiPartRange range, double estimate) => ThreadChunk(
        id: range.start == 0
            ? '${turn.id}/${message.id}'
            : '${turn.id}/${message.id}#${range.start}',
        messageIds: [message.id],
        turnId: turn.id,
        turnIndex: turnIndex,
        messageId: message.id,
        partStart: range.start,
        partEnd: range.end,
        estimate: estimate,
      );
  if (message.role != AiRole.assistant || parts.isEmpty) {
    return [whole(AiPartRange(start: 0, end: parts.length), 0)];
  }
  final nodes = groupMessageParts(parts);
  if (nodes.length <= 1) {
    final height = nodes.fold<double>(0, (sum, n) => sum + estimateNodeHeight(n));
    return [whole(AiPartRange(start: 0, end: parts.length), height)];
  }
  final target = targetNodes < 1 ? 1 : targetNodes;
  final chunks = <ThreadChunk>[];
  var start = 0;
  var end = 0;
  var nodeCount = 0;
  var height = 0.0;
  for (var n = 0; n < nodes.length; n++) {
    final node = nodes[n];
    nodeCount++;
    height += estimateNodeHeight(node);
    end += node.partCount;
    final isLast = n == nodes.length - 1;
    // Only cut where the *next* chunk starts at a top-level part: a following
    // chunk never starts with a chain-of-thought / tool group, so leading
    // chrome stays text. Chunk 0 may legitimately start with a chain.
    final canCut = !isLast && nodes[n + 1] is AiRenderPart;
    if (canCut && (nodeCount >= target || height >= kChunkTargetHeight)) {
      chunks.add(whole(AiPartRange(start: start, end: end), height));
      start = end;
      nodeCount = 0;
      height = 0;
    }
  }
  if (start < parts.length) {
    chunks.add(whole(AiPartRange(start: start, end: parts.length), height));
  }
  return chunks;
}

double estimateNodeHeight(AiRenderNode node) => switch (node) {
      AiRenderChainOfThought() ||
      AiRenderToolGroup() ||
      AiRenderReasoningGroup() =>
        34,
      AiRenderPart(:final part) => switch (part) {
          AiTextPart(:final text) =>
            (30 + (text.length / 90).ceil() * 24).clamp(60, 900).toDouble(),
          _ => 34,
        },
    };

List<ThreadTurn> reuseTurnsIfSameMembership({
  required List<ThreadTurn> previous,
  required List<AiMessage> messages,
}) {
  final next = buildTurns(messages);
  if (previous.length != next.length) return next;
  for (var i = 0; i < next.length; i++) {
    if (previous[i].id != next[i].id) return next;
    final a = previous[i].messageIds;
    final b = next[i].messageIds;
    if (a.length != b.length) return next;
    for (var j = 0; j < a.length; j++) {
      if (a[j] != b[j]) return next;
    }
  }
  return previous;
}
