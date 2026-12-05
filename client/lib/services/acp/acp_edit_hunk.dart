import 'package:ai_message_core/ai_message_core.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_isolate/teampilot_isolate.dart';

import '../diff/diff_engine.dart';
import '../diff/diff_model.dart';

/// Context lines kept before the first change and after the last.
const _acpDiffContextLines = 3;

/// Total characters (old + new, across every file) at or above which the
/// caller should compute the hunks on a worker isolate.
///
/// Myers is O(ND): a 1k-line file rewritten end to end costs about a million
/// comparisons, which is a visible frame on the UI isolate. Below this size
/// the isolate spawn and the text copy cost more than the diff itself.
const kAcpEditHunkOffloadThreshold = 32 * 1024;

/// Whether [diffs] carry enough text to be worth an isolate round-trip.
bool acpDiffsNeedOffload(List<ToolDiffSnapshot> diffs) {
  var total = 0;
  for (final diff in diffs) {
    total += diff.newText.length + (diff.oldText?.length ?? 0);
    if (total >= kAcpEditHunkOffloadThreshold) return true;
  }
  return false;
}

/// Runs [acpEditHunksFromDiffs] on a worker isolate.
///
/// The diff engine is Flutter-free by design, and the inputs (text) and output
/// ([AiEditHunk]s) are plain data, so the whole computation moves off the UI
/// isolate without a hand-written worker.
Future<List<AiEditHunk>> acpEditHunksOffIsolate(List<ToolDiffSnapshot> diffs) =>
    runCompute(() => acpEditHunksFromDiffs(diffs), debugName: 'acp-edit-hunks');

/// Turns every ACP `ToolCallContent::Diff` into an edit-card hunk.
///
/// ACP sends the pre-image (`oldText`, absent for a new file) and the
/// post-image (`newText`), so the app's Myers engine computes the alignment.
/// Encoded lines start a few rows before the first change and stop a few rows
/// after the last, or once [kAiEditHunkMaxEncodedLines] lines are emitted
/// (whichever comes first); the badges still count the whole file.
///
/// Diffs whose path is blank or that change nothing are skipped, so the
/// result may be shorter than [diffs] (and empty).
List<AiEditHunk> acpEditHunksFromDiffs(List<ToolDiffSnapshot> diffs) {
  final hunks = <AiEditHunk>[];
  for (final diff in diffs) {
    final hunk = _acpEditHunkFromDiff(diff);
    if (hunk != null) hunks.add(hunk);
  }
  return hunks;
}

/// Single-file convenience wrapper: the first hunk, or null.
AiEditHunk? acpEditHunkFromDiffs(List<ToolDiffSnapshot> diffs) {
  final hunks = acpEditHunksFromDiffs(diffs);
  return hunks.isEmpty ? null : hunks.first;
}

AiEditHunk? _acpEditHunkFromDiff(ToolDiffSnapshot diff) {
  final path = diff.path.trim();
  if (path.isEmpty) return null;

  final oldText = diff.oldText;
  if (oldText == null) {
    final total = countSplitLines(diff.newText);
    final kept = takeSplitLines(diff.newText, kAiEditHunkMaxEncodedLines);
    if (kept.isEmpty) return null;
    return AiEditHunk(
      path: path,
      lines: [
        for (var i = 0; i < kept.length; i++)
          AiEditLine(
            kind: AiEditLineKind.add,
            text: kept[i],
            lineNumber: i + 1,
          ),
      ],
      addedCount: total,
      removedCount: 0,
      startLine: 1,
    );
  }

  // The hunk only needs line text and kinds; skip the token-level inline diff
  // the full diff viewer uses, which this path would discard.
  final rows = computeLineDiff(oldText, diff.newText, inlineEdits: false).rows;
  final firstChange = rows.indexWhere((row) => row.kind != DiffRowKind.equal);
  if (firstChange < 0) return null;

  var start = firstChange - _acpDiffContextLines;
  if (start < 0) start = 0;

  var lastChange = firstChange;
  for (var r = firstChange + 1; r < rows.length; r++) {
    if (rows[r].kind != DiffRowKind.equal) lastChange = r;
  }
  var end = lastChange + 1 + _acpDiffContextLines;
  if (end > rows.length) end = rows.length;

  var added = 0;
  var removed = 0;
  for (final row in rows) {
    switch (row.kind) {
      case DiffRowKind.equal:
        break;
      case DiffRowKind.insert:
        added++;
      case DiffRowKind.delete:
        removed++;
      case DiffRowKind.modify:
        added++;
        removed++;
    }
  }

  final lines = <AiEditLine>[];
  for (var r = start; r < end; r++) {
    final row = rows[r];
    // A modify row emits a remove + an add. Take it only when both fit, so the
    // hunk never exceeds the cap and a removed/added pair is never split.
    final width = row.kind == DiffRowKind.modify ? 2 : 1;
    if (lines.length + width > kAiEditHunkMaxEncodedLines) break;
    switch (row.kind) {
      case DiffRowKind.equal:
        lines.add(
          AiEditLine(
            kind: AiEditLineKind.context,
            text: row.leftText ?? '',
            lineNumber: row.leftLineNo,
          ),
        );
      case DiffRowKind.insert:
        lines.add(
          AiEditLine(
            kind: AiEditLineKind.add,
            text: row.rightText ?? '',
            lineNumber: row.rightLineNo,
          ),
        );
      case DiffRowKind.delete:
        lines.add(
          AiEditLine(
            kind: AiEditLineKind.remove,
            text: row.leftText ?? '',
            lineNumber: row.leftLineNo,
          ),
        );
      case DiffRowKind.modify:
        lines.add(
          AiEditLine(
            kind: AiEditLineKind.remove,
            text: row.leftText ?? '',
            lineNumber: row.leftLineNo,
          ),
        );
        lines.add(
          AiEditLine(
            kind: AiEditLineKind.add,
            text: row.rightText ?? '',
            lineNumber: row.rightLineNo,
          ),
        );
    }
  }

  return AiEditHunk(
    path: path,
    lines: lines,
    addedCount: added,
    removedCount: removed,
    startLine: rows[start].leftLineNo ?? rows[start].rightLineNo,
  );
}
