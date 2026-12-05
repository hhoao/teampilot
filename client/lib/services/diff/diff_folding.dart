/// Folding of long unchanged runs in the unified diff view.
///
/// Pure functions, no Flutter dependency.
library;

import 'diff_model.dart';

/// A run of consecutive [DiffRowKind.equal] rows that the unified view hides
/// behind one placeholder line.
class DiffFoldRegion {
  const DiffFoldRegion({required this.startRow, required this.endRow});

  /// Inclusive index into the unfolded row list.
  final int startRow;

  /// Exclusive index into the unfolded row list.
  final int endRow;

  /// How many rows this region hides.
  int get hiddenCount => endRow - startRow;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DiffFoldRegion &&
          other.startRow == startRow &&
          other.endRow == endRow;

  @override
  int get hashCode => Object.hash(startRow, endRow);

  @override
  String toString() => 'DiffFoldRegion($startRow..$endRow)';
}

/// Collapses long runs of unchanged rows, keeping [context] rows on each side
/// of a change so the code around a change stays visible.
///
/// A run folds only when it hides at least [minHidden] rows: the placeholder
/// itself costs a line, so folding has to save some. Runs at the very top or
/// bottom of the file have no change on one side, so no context is kept there.
List<DiffFoldRegion> computeFoldRegions(
  List<DiffRow> rows, {
  int context = 3,
  int minHidden = 3,
}) {
  // Nothing changed: folding the whole file behind one placeholder would hide
  // the content the user opened the diff to read.
  if (!rows.any((row) => row.kind != DiffRowKind.equal)) return const [];

  final regions = <DiffFoldRegion>[];
  var i = 0;
  while (i < rows.length) {
    if (rows[i].kind != DiffRowKind.equal) {
      i++;
      continue;
    }
    final start = i;
    while (i < rows.length && rows[i].kind == DiffRowKind.equal) {
      i++;
    }
    final end = i;
    final head = start == 0 ? 0 : context;
    final tail = end == rows.length ? 0 : context;
    final foldStart = start + head;
    final foldEnd = end - tail;
    if (foldEnd - foldStart >= minHidden) {
      regions.add(DiffFoldRegion(startRow: foldStart, endRow: foldEnd));
    }
  }
  return regions;
}
