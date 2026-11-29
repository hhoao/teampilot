import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/diff/diff_folding.dart';
import 'package:teampilot/services/diff/diff_model.dart';

DiffRow _equal(int no) => DiffRow(
  kind: DiffRowKind.equal,
  leftLineNo: no,
  rightLineNo: no,
  leftText: 'line $no',
  rightText: 'line $no',
);

DiffRow _change(int no) =>
    DiffRow(kind: DiffRowKind.delete, leftLineNo: no, leftText: 'old $no');

void main() {
  group('computeFoldRegions', () {
    test('keeps context on each side and folds the middle', () {
      final rows = <DiffRow>[
        for (var i = 1; i <= 20; i++) _equal(i),
        _change(21),
        for (var i = 22; i <= 41; i++) _equal(i),
        _change(42),
        for (var i = 43; i <= 62; i++) _equal(i),
      ];

      final regions = computeFoldRegions(rows, context: 3, minHidden: 3);

      expect(regions, const [
        // No change above the leading run: no head context.
        DiffFoldRegion(startRow: 0, endRow: 17),
        DiffFoldRegion(startRow: 24, endRow: 38),
        // No change below the trailing run: no tail context.
        DiffFoldRegion(startRow: 45, endRow: 62),
      ]);
    });

    test('short runs stay visible', () {
      final rows = <DiffRow>[
        _change(1),
        for (var i = 2; i <= 9; i++) _equal(i),
        _change(10),
      ];

      // 8 unchanged rows - 3 context above - 3 below leaves 2 hidden, less than
      // the 3 needed to be worth a placeholder.
      expect(computeFoldRegions(rows, context: 3, minHidden: 3), isEmpty);
    });

    test('a diff with no changes is never folded', () {
      final rows = [for (var i = 1; i <= 50; i++) _equal(i)];

      expect(computeFoldRegions(rows), isEmpty);
    });
  });
}
