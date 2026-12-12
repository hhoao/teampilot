import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/diff/diff_decoration_mapper.dart';
import 'package:teampilot/services/diff/diff_engine.dart';
import 'package:teampilot/services/diff/diff_folding.dart';
import 'package:teampilot/services/diff/diff_model.dart';

const _colors = DiffColors(
  addBand: Color(0x222EA043),
  addInline: Color(0x552EA043),
  removeBand: Color(0x22FF0000),
  removeInline: Color(0x55FF0000),
  fillerBand: Color(0x11000000),
  ribbonAdd: Color(0x332EA043),
  ribbonRemove: Color(0x33FF0000),
  ribbonModify: Color(0x330000FF),
);

void main() {
  group('buildDiffPaneTexts', () {
    test('both panes have equal visual line count with blank fillers', () {
      final rows = computeLineDiff('a\nc', 'a\nb\nc').rows;
      final texts = buildDiffPaneTexts(rows);

      final leftLines = texts.leftText.split('\n');
      final rightLines = texts.rightText.split('\n');
      expect(leftLines.length, rightLines.length);
      expect(leftLines.length, rows.length);
      // The inserted 'b' has a blank filler on the left.
      expect(leftLines.contains(''), isTrue);
      expect(rightLines.contains('b'), isTrue);
    });

    test('line numbers are null on filler rows', () {
      final rows = computeLineDiff('a\nc', 'a\nb\nc').rows;
      final texts = buildDiffPaneTexts(rows);
      // Some left number is null (the filler opposite the insert).
      expect(texts.leftNumbers.contains(null), isTrue);
      // Right side numbers are all present (pure insertion).
      expect(texts.rightNumbers.every((n) => n != null), isTrue);
    });
  });

  group('buildUnifiedPane', () {
    test('modify row expands to an old line then a new line', () {
      final rows = computeLineDiff('value old', 'value new').rows;
      final pane = buildUnifiedPane(rows, _colors);
      final lines = pane.text.split('\n');

      expect(lines, ['value old', 'value new']);
      expect(pane.numbers, [1, 1]);
      // One modify block spanning the two unified lines.
      expect(pane.blocks.length, 1);
      expect(pane.blocks.single.startRow, 0);
      expect(pane.blocks.single.endRow, 2);
    });

    test('a change run emits all old-side lines before any new-side line', () {
      const rows = [
        DiffRow(
          kind: DiffRowKind.equal,
          leftLineNo: 1,
          rightLineNo: 1,
          leftText: 'keep',
          rightText: 'keep',
        ),
        DiffRow(kind: DiffRowKind.delete, leftLineNo: 2, leftText: 'old a'),
        DiffRow(
          kind: DiffRowKind.modify,
          leftLineNo: 3,
          rightLineNo: 2,
          leftText: 'old b',
          rightText: 'new b',
        ),
        DiffRow(kind: DiffRowKind.insert, rightLineNo: 3, rightText: 'new c'),
      ];
      final pane = buildUnifiedPane(rows, _colors);

      expect(pane.text.split('\n'), [
        'keep',
        'old a',
        'old b',
        'new b',
        'new c',
      ]);
      expect(pane.numbers, [1, 2, 3, 2, 3]);
      expect(pane.blocks.single.startRow, 1);
      expect(pane.blocks.single.endRow, 5);
    });

    test('a trailing blank insert still gets an add band', () {
      const rows = [
        DiffRow(
          kind: DiffRowKind.equal,
          leftLineNo: 1,
          rightLineNo: 1,
          leftText: 'a',
          rightText: 'a',
        ),
        DiffRow(kind: DiffRowKind.insert, rightLineNo: 2, rightText: 'b'),
        DiffRow(kind: DiffRowKind.insert, rightLineNo: 3, rightText: ''),
      ];
      final pane = buildUnifiedPane(rows, _colors);

      expect(pane.text.split('\n'), ['a', 'b', '']);
      final addBands = pane.decorations
          .where((d) => d.color == _colors.addBand)
          .map((d) => d.selection.start.index)
          .toList();
      expect(addBands, [1, 2]);
      // The block covers the two inserts only, endRow exclusive.
      expect(pane.blocks.single.startRow, 1);
      expect(pane.blocks.single.endRow, 3);
    });

    test('a fold region collapses to one placeholder line', () {
      final rows = [
        const DiffRow(kind: DiffRowKind.insert, rightLineNo: 1, rightText: 'top'),
        for (var i = 2; i <= 15; i++)
          DiffRow(
            kind: DiffRowKind.equal,
            leftLineNo: i,
            rightLineNo: i,
            leftText: 'c$i',
            rightText: 'c$i',
          ),
        const DiffRow(
          kind: DiffRowKind.insert,
          rightLineNo: 16,
          rightText: 'bottom',
        ),
      ];
      final folds = computeFoldRegions(rows, context: 2, minHidden: 3);
      expect(folds, hasLength(1));

      final pane = buildUnifiedPane(
        rows,
        _colors,
        folds: folds,
        foldLabel: (hidden) => '⋯ $hidden',
      );

      expect(pane.text.split('\n'), [
        'top',
        'c2',
        'c3',
        '⋯ 10',
        'c14',
        'c15',
        'bottom',
      ]);
      expect(pane.lines[3].isFold, isTrue);
      expect(pane.lines[3].foldRegion, 0);
      expect(pane.numbers[3], isNull);
      // Folded context does not swallow the real change blocks.
      expect(pane.blocks, hasLength(2));
      expect(pane.blocks.first.endRow, 1);
      expect(pane.blocks.last.startRow, 6);
    });

    test('context lines carry numbers and no decorations', () {
      final rows = computeLineDiff('a\nb', 'a\nB').rows;
      final pane = buildUnifiedPane(rows, _colors);
      // Line 0 is context 'a' with no band.
      expect(pane.text.split('\n').first, 'a');
      final line0Decorations = pane.decorations.where(
        (d) => d.selection.baseIndex == 0,
      );
      expect(line0Decorations, isEmpty);
    });

    test('an equal row whose sides differ only in indent shows the new text', () {
      const rows = [
        DiffRow(
          kind: DiffRowKind.equal,
          leftLineNo: 1,
          rightLineNo: 1,
          leftText: '    if x:',
          rightText: '  if x:',
        ),
      ];
      final pane = buildUnifiedPane(rows, _colors);

      expect(pane.text, '  if x:');
      expect(pane.decorations, isEmpty);
      expect(pane.blocks, isEmpty);
    });

    test('separate changes produce separate blocks', () {
      final rows = computeLineDiff('a\nb\nc\nd\ne', 'a\nB\nc\nd\nE').rows;
      final pane = buildUnifiedPane(rows, _colors);
      expect(pane.blocks.length, 2);
    });
  });

  group('buildDiffPaneDecorations', () {
    test('equal rows produce no decorations', () {
      final rows = computeLineDiff('a\nb', 'a\nb').rows;
      final deco = buildDiffPaneDecorations(rows, _colors);
      expect(deco.left, isEmpty);
      expect(deco.right, isEmpty);
    });

    test('insert puts an add band right and a filler band left', () {
      final rows = computeLineDiff('a', 'a\nb').rows;
      final deco = buildDiffPaneDecorations(rows, _colors);

      expect(
        deco.right.any((d) => d.fillLine && d.color == _colors.addBand),
        isTrue,
      );
      expect(
        deco.left.any((d) => d.fillLine && d.color == _colors.fillerBand),
        isTrue,
      );
    });

    test('modify row has bands plus inline ranges on the changed side', () {
      final rows = computeLineDiff(
        'LABEL, REMARK',
        'LABEL, REMARK, LEVEL',
      ).rows;
      final deco = buildDiffPaneDecorations(rows, _colors);

      // Right gets the add band + at least one non-fillLine inline range.
      expect(
        deco.right.any((d) => d.fillLine && d.color == _colors.addBand),
        isTrue,
      );
      final inline = deco.right.where((d) => !d.fillLine).toList();
      expect(inline, isNotEmpty);
      expect(inline.first.color, _colors.addInline);
      // Inline range is intra-line (single line index).
      expect(
        inline.first.selection.baseIndex,
        inline.first.selection.extentIndex,
      );
    });
  });
}
