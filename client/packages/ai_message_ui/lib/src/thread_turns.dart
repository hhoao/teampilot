import 'package:ai_message_core/ai_message_core.dart';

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
  List<TranscriptEntry> entries,
) {
  final byId = {for (final e in entries) e.id: e};
  final buf = StringBuffer(turn.id);
  for (final id in turn.entryIds) {
    final entry = byId[id];
    buf.write('|');
    buf.write(entry == null ? 'missing:$id' : entryContentIdentity(entry));
  }
  return buf.toString();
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
