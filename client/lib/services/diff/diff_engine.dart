/// Pure diff engine: Myers O(ND) line diff + token-level inline diff, producing
/// aligned [DiffRow]s for the side-by-side viewer.
///
/// No Flutter dependency so it can run in an isolate (`compute()`).
library;

import 'diff_model.dart';
import 'diff_options.dart';
import 'line_pairing.dart';

/// Computes an aligned line diff between [left] and [right].
///
/// Replace blocks (adjacent delete-run + insert-run) are paired in index order
/// for now; similarity-based pairing is layered on in `line_pairing.dart`
/// (task 2). Paired lines additionally get char-level inline edits unless
/// [inlineEdits] is false.
DiffResult computeLineDiff(
  String left,
  String right, {
  DiffOptions options = DiffOptions.none,
  bool inlineEdits = true,
}) {
  final leftLines = _splitLines(left);
  final rightLines = _splitLines(right);

  final edits = _myers<String>(
    leftLines,
    rightLines,
    (a, b) => options.normalize(a) == options.normalize(b),
  );

  final rows = <DiffRow>[];
  var leftNo = 1;
  var rightNo = 1;
  var i = 0;
  while (i < edits.length) {
    final edit = edits[i];
    if (edit.type == _EditType.equal) {
      rows.add(
        DiffRow(
          kind: DiffRowKind.equal,
          leftLineNo: leftNo,
          rightLineNo: rightNo,
          leftText: leftLines[edit.aIndex],
          rightText: rightLines[edit.bIndex],
        ),
      );
      leftNo++;
      rightNo++;
      i++;
      continue;
    }

    // Gather a maximal change block of consecutive non-equal edits.
    final dels = <String>[];
    final ins = <String>[];
    while (i < edits.length && edits[i].type != _EditType.equal) {
      final e = edits[i];
      if (e.type == _EditType.delete) {
        dels.add(leftLines[e.aIndex]);
      } else {
        ins.add(rightLines[e.bIndex]);
      }
      i++;
    }
    rows.addAll(
      buildChangeRows(
        dels,
        ins,
        leftStartNo: leftNo,
        rightStartNo: rightNo,
        options: options,
        inlineEdits: inlineEdits,
      ),
    );
    leftNo += dels.length;
    rightNo += ins.length;
  }

  return DiffResult(rows: rows, blocks: buildBlocks(rows));
}

/// Aligns a single change block ([dels] removed lines + [ins] added lines) into
/// modify/delete/insert rows. When [inlineEdits] is true, modify rows also get
/// token-level inline edits; callers that only need line text (an edit-card
/// hunk) pass false to skip the token diff.
///
/// Exposed so the unified-diff parser can reuse the same pairing + inline logic
/// on the +/- runs git already classified.
List<DiffRow> buildChangeRows(
  List<String> dels,
  List<String> ins, {
  required int leftStartNo,
  required int rightStartNo,
  DiffOptions options = DiffOptions.none,
  bool inlineEdits = true,
  bool collapseReindent = true,
}) {
  final rows = <DiffRow>[];
  final ops = pairChangeBlock(dels, ins, options: options);
  for (final op in ops) {
    switch (op.kind) {
      case PairOpKind.modify:
        final left = dels[op.leftIndex];
        final right = ins[op.rightIndex];
        final leftLineNo = leftStartNo + op.leftIndex;
        final rightLineNo = rightStartNo + op.rightIndex;
        // A pair that differs only in whitespace is not a real edit — git can
        // still classify a re-indented line as -/+. Render it as context so a
        // pure re-indent does not split the real change into fragments.
        //
        // [collapseReindent] is false when the pair also differs in its
        // end-of-file newline: the text is identical, but the change is real
        // and must stay visible.
        if (collapseReindent &&
            options.normalize(left) == options.normalize(right)) {
          rows.add(
            DiffRow(
              kind: DiffRowKind.equal,
              leftLineNo: leftLineNo,
              rightLineNo: rightLineNo,
              leftText: left,
              rightText: right,
            ),
          );
          break;
        }
        final inline = inlineEdits ? _inlineEdits(left, right, options) : null;
        rows.add(
          DiffRow(
            kind: DiffRowKind.modify,
            leftLineNo: leftLineNo,
            rightLineNo: rightLineNo,
            leftText: left,
            rightText: right,
            leftInline: inline?.left ?? const [],
            rightInline: inline?.right ?? const [],
          ),
        );
      case PairOpKind.delete:
        rows.add(
          DiffRow(
            kind: DiffRowKind.delete,
            leftLineNo: leftStartNo + op.leftIndex,
            leftText: dels[op.leftIndex],
          ),
        );
      case PairOpKind.insert:
        rows.add(
          DiffRow(
            kind: DiffRowKind.insert,
            rightLineNo: rightStartNo + op.rightIndex,
            rightText: ins[op.rightIndex],
          ),
        );
    }
  }
  return rows;
}

/// Groups consecutive non-equal rows into [DiffBlock]s for the ribbon and
/// next/previous-change navigation.
List<DiffBlock> buildBlocks(List<DiffRow> rows) {
  final blocks = <DiffBlock>[];
  var i = 0;
  while (i < rows.length) {
    if (rows[i].kind == DiffRowKind.equal) {
      i++;
      continue;
    }
    final start = i;
    var sawModify = false;
    var sawInsert = false;
    var sawDelete = false;
    while (i < rows.length && rows[i].kind != DiffRowKind.equal) {
      switch (rows[i].kind) {
        case DiffRowKind.modify:
          sawModify = true;
        case DiffRowKind.insert:
          sawInsert = true;
        case DiffRowKind.delete:
          sawDelete = true;
        case DiffRowKind.equal:
          break;
      }
      i++;
    }
    final DiffRowKind kind;
    if (sawModify || (sawInsert && sawDelete)) {
      kind = DiffRowKind.modify;
    } else if (sawInsert) {
      kind = DiffRowKind.insert;
    } else {
      kind = DiffRowKind.delete;
    }
    blocks.add(DiffBlock(startRow: start, endRow: i, kind: kind));
  }
  return blocks;
}

/// Char ranges of [left]/[right] that changed, diffed at *token* granularity so
/// a highlight covers a whole word or operator. A char-level diff would light
/// up a single `!` or `,` and read as noise next to the line band.
///
/// Whitespace is still tokenized (it keeps the alignment stable and lets
/// adjacent edits coalesce), but when the options make whitespace
/// insignificant a range that trims down to nothing is dropped: painting the
/// reader's indentation is invisible and only adds noise.
({List<InlineEdit> left, List<InlineEdit> right}) _inlineEdits(
  String left,
  String right,
  DiffOptions options,
) {
  final a = _tokenize(left);
  final b = _tokenize(right);
  final edits = _myers<_Token>(a, b, (x, y) => _sameToken(x, y, options));
  final trimWhitespace =
      options.ignoreWhitespace || options.ignoreTrimWhitespace;

  final leftEdits = <InlineEdit>[];
  final rightEdits = <InlineEdit>[];
  for (final e in edits) {
    switch (e.type) {
      case _EditType.equal:
        break;
      case _EditType.delete:
        final token = a[e.aIndex];
        _extend(
          leftEdits,
          token.start,
          token.start + token.text.length,
          isAdd: false,
        );
      case _EditType.insert:
        final token = b[e.bIndex];
        _extend(
          rightEdits,
          token.start,
          token.start + token.text.length,
          isAdd: true,
        );
    }
  }
  if (trimWhitespace) {
    _trimEdits(leftEdits, left);
    _trimEdits(rightEdits, right);
  }
  return (left: leftEdits, right: rightEdits);
}

bool _sameToken(_Token a, _Token b, DiffOptions options) =>
    options.ignoreCase
        ? a.text.toLowerCase() == b.text.toLowerCase()
        : a.text == b.text;

/// A word, a whitespace run, or a run of punctuation/other characters.
class _Token {
  const _Token(this.text, this.start);

  final String text;
  final int start;
}

/// Identifiers/numbers, whitespace, and everything else. Splitting punctuation
/// into runs (not single chars) keeps `!=`, `):`, or a CJK phrase together.
final RegExp _kTokenPattern = RegExp(r'[A-Za-z0-9_]+|\s+|[^\sA-Za-z0-9_]+');

List<_Token> _tokenize(String line) => [
  for (final match in _kTokenPattern.allMatches(line))
    _Token(match[0]!, match.start),
];

/// Drops whitespace-only edits and strips leading/trailing whitespace from the
/// rest, so a highlight never covers invisible indentation. Runs after
/// coalescing, so `", LEVEL"` stays one range instead of `","` + `"LEVEL"`.
void _trimEdits(List<InlineEdit> edits, String text) {
  var kept = 0;
  for (final edit in edits) {
    var start = edit.start;
    var end = edit.end;
    while (start < end && _isSpace(text.codeUnitAt(start))) {
      start++;
    }
    while (end > start && _isSpace(text.codeUnitAt(end - 1))) {
      end--;
    }
    if (start >= end) continue;
    edits[kept++] = InlineEdit(start: start, end: end, isAdd: edit.isAdd);
  }
  edits.removeRange(kept, edits.length);
}

bool _isSpace(int codeUnit) => codeUnit <= 0x20;

void _extend(
  List<InlineEdit> edits,
  int start,
  int end, {
  required bool isAdd,
}) {
  if (edits.isNotEmpty && edits.last.end == start) {
    final prev = edits.removeLast();
    edits.add(InlineEdit(start: prev.start, end: end, isAdd: isAdd));
  } else {
    edits.add(InlineEdit(start: start, end: end, isAdd: isAdd));
  }
}

List<String> _splitLines(String text) {
  if (text.isEmpty) return const [];
  final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = normalized.split('\n');
  // Drop a single trailing empty element from a final newline so "a\nb\n"
  // diffs as two lines, matching typical line semantics.
  if (lines.length > 1 && lines.last.isEmpty) {
    lines.removeLast();
  }
  return lines;
}

// --- Myers O(ND) diff (Coglan formulation) ---------------------------------

enum _EditType { equal, delete, insert }

class _Edit {
  const _Edit(this.type, this.aIndex, this.bIndex);
  final _EditType type;
  final int aIndex; // index into a; -1 for insert
  final int bIndex; // index into b; -1 for delete
}

List<_Edit> _myers<T>(List<T> a, List<T> b, bool Function(T, T) eq) {
  final n = a.length;
  final m = b.length;
  if (n == 0 && m == 0) return const [];
  if (n == 0) {
    return [for (var j = 0; j < m; j++) _Edit(_EditType.insert, -1, j)];
  }
  if (m == 0) {
    return [for (var k = 0; k < n; k++) _Edit(_EditType.delete, k, -1)];
  }

  final max = n + m;
  final offset = max;
  final v = List<int>.filled(2 * max + 1, 0);
  final trace = <List<int>>[];
  var dFinal = -1;

  outer:
  for (var d = 0; d <= max; d++) {
    trace.add(List<int>.from(v));
    for (var k = -d; k <= d; k += 2) {
      int x;
      if (k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1])) {
        x = v[offset + k + 1]; // move down (insert from b)
      } else {
        x = v[offset + k - 1] + 1; // move right (delete from a)
      }
      var y = x - k;
      while (x < n && y < m && eq(a[x], b[y])) {
        x++;
        y++;
      }
      v[offset + k] = x;
      if (x >= n && y >= m) {
        dFinal = d;
        break outer;
      }
    }
  }

  final path = <_Edit>[];
  var x = n;
  var y = m;
  for (var d = dFinal; d >= 0; d--) {
    final vPrev = trace[d];
    final k = x - y;
    int prevK;
    if (k == -d || (k != d && vPrev[offset + k - 1] < vPrev[offset + k + 1])) {
      prevK = k + 1;
    } else {
      prevK = k - 1;
    }
    final prevX = vPrev[offset + prevK];
    final prevY = prevX - prevK;
    while (x > prevX && y > prevY) {
      path.add(_Edit(_EditType.equal, x - 1, y - 1));
      x--;
      y--;
    }
    if (d > 0) {
      if (x == prevX) {
        path.add(_Edit(_EditType.insert, -1, y - 1));
      } else {
        path.add(_Edit(_EditType.delete, x - 1, -1));
      }
    }
    x = prevX;
    y = prevY;
  }

  return path.reversed.toList();
}
