/// Maps aligned [DiffRow]s onto what the two re-editor panes need: per-side
/// text + gutter line numbers (theme-independent) and per-side
/// [CodeLineDecoration]s (theme-dependent).
///
/// Both panes always have exactly `rows.length` visual lines (fillers are blank
/// lines), so the two editors align line-for-line and vertical scroll maps 1:1.
library;

import 'dart:ui';

import 'package:re_editor/re_editor.dart';

import 'diff_folding.dart';
import 'diff_model.dart';

/// Color palette for diff backgrounds. Bands are faint full-line fills; inline
/// colors are stronger and drawn over the band on modify rows.
class DiffColors {
  const DiffColors({
    required this.addBand,
    required this.addInline,
    required this.removeBand,
    required this.removeInline,
    required this.fillerBand,
    required this.ribbonAdd,
    required this.ribbonRemove,
    required this.ribbonModify,
  });

  final Color addBand;
  final Color addInline;
  final Color removeBand;
  final Color removeInline;

  /// Muted band painted on the empty side opposite an insert/delete.
  final Color fillerBand;

  /// Center-gutter connecting-ribbon fills, one per change kind.
  final Color ribbonAdd;
  final Color ribbonRemove;
  final Color ribbonModify;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DiffColors &&
          other.addBand == addBand &&
          other.addInline == addInline &&
          other.removeBand == removeBand &&
          other.removeInline == removeInline &&
          other.fillerBand == fillerBand &&
          other.ribbonAdd == ribbonAdd &&
          other.ribbonRemove == ribbonRemove &&
          other.ribbonModify == ribbonModify;

  @override
  int get hashCode => Object.hash(
    addBand,
    addInline,
    removeBand,
    removeInline,
    fillerBand,
    ribbonAdd,
    ribbonRemove,
    ribbonModify,
  );
}

/// Theme-independent text + gutter numbers for both panes.
class DiffPaneTexts {
  const DiffPaneTexts({
    required this.leftText,
    required this.rightText,
    required this.leftNumbers,
    required this.rightNumbers,
  });

  final String leftText;
  final String rightText;

  /// One entry per visual line; null marks a filler line (no number).
  final List<int?> leftNumbers;
  final List<int?> rightNumbers;
}

/// Theme-dependent decorations for both panes.
class DiffPaneDecorations {
  const DiffPaneDecorations({required this.left, required this.right});

  final List<CodeLineDecoration> left;
  final List<CodeLineDecoration> right;
}

/// Gutter data for one unified line: both sides' source line numbers, the
/// change sign, and whether the line is a collapsed-run placeholder.
class UnifiedLineMeta {
  const UnifiedLineMeta({
    this.oldLineNo,
    this.newLineNo,
    this.kind = DiffRowKind.equal,
    this.foldRegion,
  });

  /// Source line number on the old side, or null when this line has no old
  /// counterpart.
  final int? oldLineNo;

  /// Source line number on the new side, or null when this line has no new
  /// counterpart.
  final int? newLineNo;

  /// [DiffRowKind.equal], [DiffRowKind.delete] or [DiffRowKind.insert]. A
  /// modify row contributes a delete line plus an insert line.
  final DiffRowKind kind;

  /// Index into the fold-region list when this line stands in for a hidden
  /// unchanged run; null for real content lines.
  final int? foldRegion;

  bool get isFold => foldRegion != null;

  String get sign => switch (kind) {
    DiffRowKind.delete => '-',
    DiffRowKind.insert => '+',
    _ => '',
  };
}

/// Single-column unified rendering: text, per-line gutter data, decorations,
/// and the change blocks in unified-line coordinates (for navigation + overview
/// ruler).
class UnifiedPane {
  const UnifiedPane({
    required this.text,
    required this.lines,
    required this.decorations,
    required this.blocks,
  });

  final String text;

  /// One entry per visual line.
  final List<UnifiedLineMeta> lines;

  final List<CodeLineDecoration> decorations;

  /// Change blocks with [DiffBlock.startRow]/[DiffBlock.endRow] as unified line
  /// indices.
  final List<DiffBlock> blocks;

  /// Total unified line count.
  int get lineCount => lines.length;

  /// The source line number each visual line represents (old side on removed
  /// lines, new side otherwise) — the number a single-column gutter would show.
  List<int?> get numbers => [
    for (final line in lines) line.oldLineNo ?? line.newLineNo,
  ];
}

DiffPaneTexts buildDiffPaneTexts(List<DiffRow> rows) {
  final left = StringBuffer();
  final right = StringBuffer();
  final leftNumbers = <int?>[];
  final rightNumbers = <int?>[];
  for (var i = 0; i < rows.length; i++) {
    final row = rows[i];
    if (i > 0) {
      left.write('\n');
      right.write('\n');
    }
    left.write(row.leftText ?? '');
    right.write(row.rightText ?? '');
    leftNumbers.add(row.leftLineNo);
    rightNumbers.add(row.rightLineNo);
  }
  return DiffPaneTexts(
    leftText: left.toString(),
    rightText: right.toString(),
    leftNumbers: leftNumbers,
    rightNumbers: rightNumbers,
  );
}

/// Renders [rows] as one unified column.
///
/// [folds] (from [computeFoldRegions]) each collapse to a single placeholder
/// line; [foldLabel] supplies that line's text. Expanded regions are simply
/// left out of [folds] by the caller.
UnifiedPane buildUnifiedPane(
  List<DiffRow> rows,
  DiffColors colors, {
  List<DiffFoldRegion> folds = const [],
  String Function(int hiddenCount)? foldLabel,
}) {
  final buffer = StringBuffer();
  final lines = <UnifiedLineMeta>[];
  final decorations = <CodeLineDecoration>[];
  final blocks = <DiffBlock>[];
  var line = 0;

  void emit(String text, UnifiedLineMeta meta) {
    if (line > 0) buffer.write('\n');
    buffer.write(text);
    lines.add(meta);
  }

  CodeLineDecoration band(int at, Color color) => CodeLineDecoration(
    selection: CodeLineSelection.collapsed(index: at, offset: 0),
    color: color,
    fillLine: true,
  );

  CodeLineDecoration inline(int at, InlineEdit edit, Color color) =>
      CodeLineDecoration(
        selection: CodeLineSelection(
          baseIndex: at,
          baseOffset: edit.start,
          extentIndex: at,
          extentOffset: edit.end,
        ),
        color: color,
      );

  var i = 0;
  var foldIndex = 0;
  while (i < rows.length) {
    if (foldIndex < folds.length && folds[foldIndex].startRow == i) {
      final fold = folds[foldIndex];
      emit(
        foldLabel?.call(fold.hiddenCount) ?? '⋯ ${fold.hiddenCount}',
        UnifiedLineMeta(foldRegion: foldIndex),
      );
      decorations.add(band(line, colors.fillerBand));
      line++;
      i = fold.endRow;
      foldIndex++;
      continue;
    }
    if (rows[i].kind == DiffRowKind.equal) {
      final row = rows[i];
      // Prefer the new side: an "equal" row may still carry a re-indented old
      // text, and the single column shows the file as it reads now.
      emit(
        row.rightText ?? row.leftText ?? '',
        UnifiedLineMeta(
          oldLineNo: row.leftLineNo,
          newLineNo: row.rightLineNo,
        ),
      );
      line++;
      i++;
      continue;
    }

    // One change run renders like a git hunk: every old-side line first, then
    // every new-side line. Pairing a deleted line with a similar inserted line
    // (a modify row) is a side-by-side concept — emitting it inline would
    // interleave old/new lines and repeat near-identical text, which reads as
    // a jumble of red/green fragments instead of "this block became that one".
    final startRow = line;
    var sawModify = false;
    var sawAdd = false;
    var sawRemove = false;
    var end = i;
    while (end < rows.length && rows[end].kind != DiffRowKind.equal) {
      switch (rows[end].kind) {
        case DiffRowKind.modify:
          sawModify = true;
        case DiffRowKind.insert:
          sawAdd = true;
        case DiffRowKind.delete:
          sawRemove = true;
        case DiffRowKind.equal:
          break;
      }
      end++;
    }

    for (var j = i; j < end; j++) {
      final row = rows[j];
      final text = row.leftText;
      if (text == null) continue; // pure insert: no old-side line
      emit(
        text,
        UnifiedLineMeta(oldLineNo: row.leftLineNo, kind: DiffRowKind.delete),
      );
      decorations.add(band(line, colors.removeBand));
      for (final edit in row.leftInline) {
        decorations.add(inline(line, edit, colors.removeInline));
      }
      line++;
    }
    for (var j = i; j < end; j++) {
      final row = rows[j];
      final text = row.rightText;
      if (text == null) continue; // pure delete: no new-side line
      emit(
        text,
        UnifiedLineMeta(newLineNo: row.rightLineNo, kind: DiffRowKind.insert),
      );
      decorations.add(band(line, colors.addBand));
      for (final edit in row.rightInline) {
        decorations.add(inline(line, edit, colors.addInline));
      }
      line++;
    }

    final DiffRowKind kind;
    if (sawModify || (sawAdd && sawRemove)) {
      kind = DiffRowKind.modify;
    } else if (sawAdd) {
      kind = DiffRowKind.insert;
    } else {
      kind = DiffRowKind.delete;
    }
    blocks.add(DiffBlock(startRow: startRow, endRow: line, kind: kind));
    i = end;
  }

  return UnifiedPane(
    text: buffer.toString(),
    lines: lines,
    decorations: decorations,
    blocks: blocks,
  );
}

DiffPaneDecorations buildDiffPaneDecorations(
  List<DiffRow> rows,
  DiffColors colors,
) {
  final left = <CodeLineDecoration>[];
  final right = <CodeLineDecoration>[];

  CodeLineDecoration band(int line, Color color) => CodeLineDecoration(
    selection: CodeLineSelection.collapsed(index: line, offset: 0),
    color: color,
    fillLine: true,
  );

  CodeLineDecoration inline(int line, InlineEdit edit, Color color) =>
      CodeLineDecoration(
        selection: CodeLineSelection(
          baseIndex: line,
          baseOffset: edit.start,
          extentIndex: line,
          extentOffset: edit.end,
        ),
        color: color,
      );

  for (var i = 0; i < rows.length; i++) {
    final row = rows[i];
    switch (row.kind) {
      case DiffRowKind.equal:
        break;
      case DiffRowKind.delete:
        left.add(band(i, colors.removeBand));
        right.add(band(i, colors.fillerBand));
      case DiffRowKind.insert:
        left.add(band(i, colors.fillerBand));
        right.add(band(i, colors.addBand));
      case DiffRowKind.modify:
        // Band first, inline ranges on top (later in list = painted above).
        left.add(band(i, colors.removeBand));
        right.add(band(i, colors.addBand));
        for (final edit in row.leftInline) {
          left.add(inline(i, edit, colors.removeInline));
        }
        for (final edit in row.rightInline) {
          right.add(inline(i, edit, colors.addInline));
        }
    }
  }
  return DiffPaneDecorations(left: left, right: right);
}
