import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

HistoryPage paginateHistory({
  required HistoryCursor cursor,
  required Iterable<HistoryEntry> entries,
}) {
  final newestFirst = entries.toList(growable: false).reversed.toList();
  if (cursor.offset > newestFirst.length) {
    throw StateError('History cursor is beyond the decoded snapshot');
  }
  final anchor = cursor.anchor;
  if (anchor != null) {
    final expected = newestFirst.isEmpty
        ? null
        : cursor.offset > 0
        ? newestFirst[cursor.offset - 1].id
        : newestFirst.first.id;
    if (expected != anchor) {
      throw StateError('History cursor anchor does not match its snapshot');
    }
  }

  final end = cursor.offset + cursor.limit < newestFirst.length
      ? cursor.offset + cursor.limit
      : newestFirst.length;
  final pageEntries = newestFirst.sublist(cursor.offset, end);
  final hasMore = end < newestFirst.length;
  return HistoryPage(
    snapshotId: cursor.snapshotId,
    hasMore: hasMore,
    entries: pageEntries,
    nextCursor: hasMore
        ? HistoryCursor(
            context: cursor.context,
            snapshotId: cursor.snapshotId,
            source: cursor.source,
            revision: cursor.revision,
            offset: end,
            anchor: pageEntries.last.id,
            limit: cursor.limit,
          )
        : null,
  );
}
