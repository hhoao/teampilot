import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/diff/diff_engine.dart';
import 'package:teampilot/services/diff/diff_model.dart';
import 'package:teampilot/services/diff/diff_options.dart';

void main() {
  group('computeLineDiff', () {
    test('identical text yields all equal rows and no blocks', () {
      final result = computeLineDiff('a\nb\nc', 'a\nb\nc');

      expect(result.rows.map((r) => r.kind), everyElement(DiffRowKind.equal));
      expect(result.hasChanges, isFalse);
      expect(result.rows.length, 3);
      expect(result.rows[0].leftLineNo, 1);
      expect(result.rows[0].rightLineNo, 1);
    });

    test('pure insertion produces insert rows with left fillers', () {
      final result = computeLineDiff('a\nc', 'a\nb\nc');

      final insert = result.rows.firstWhere(
        (r) => r.kind == DiffRowKind.insert,
      );
      expect(insert.rightText, 'b');
      expect(insert.hasLeft, isFalse);
      expect(insert.rightLineNo, 2);
      expect(result.addedLines, 1);
      expect(result.removedLines, 0);
    });

    test('pure deletion produces delete rows with right fillers', () {
      final result = computeLineDiff('a\nb\nc', 'a\nc');

      final delete = result.rows.firstWhere(
        (r) => r.kind == DiffRowKind.delete,
      );
      expect(delete.leftText, 'b');
      expect(delete.hasRight, isFalse);
      expect(delete.leftLineNo, 2);
      expect(result.removedLines, 1);
    });

    test(
      'changed line becomes a modify row with line numbers on both sides',
      () {
        final result = computeLineDiff('hello world', 'hello there');

        expect(result.rows.length, 1);
        final row = result.rows.single;
        expect(row.kind, DiffRowKind.modify);
        expect(row.leftLineNo, 1);
        expect(row.rightLineNo, 1);
        expect(row.leftText, 'hello world');
        expect(row.rightText, 'hello there');
      },
    );

    test('modify row carries coalesced inline char edits', () {
      // "LABEL, REMARK" -> "LABEL, REMARK, LEVEL": only ", LEVEL" added.
      final result = computeLineDiff('LABEL, REMARK', 'LABEL, REMARK, LEVEL');
      final row = result.rows.single;

      expect(row.kind, DiffRowKind.modify);
      expect(row.leftInline, isEmpty);
      expect(row.rightInline.length, 1);
      final edit = row.rightInline.single;
      expect(edit.isAdd, isTrue);
      expect(row.rightText!.substring(edit.start, edit.end), ', LEVEL');
    });

    test('inline highlight covers a whole token, not a single character', () {
      // A char-level diff would highlight only the trailing "b"; a token-level
      // diff marks the changed word on both sides.
      final result = computeLineDiff('value = aaa', 'value = aaab');
      final row = result.rows.single;

      expect(
        row.leftText!.substring(
          row.leftInline.single.start,
          row.leftInline.single.end,
        ),
        'aaa',
      );
      expect(
        row.rightText!.substring(
          row.rightInline.single.start,
          row.rightInline.single.end,
        ),
        'aaab',
      );
    });

    test('inlineEdits: false keeps the rows but skips the token diff', () {
      final result = computeLineDiff(
        'a\nvalue = aaa\nc',
        'a\nvalue = aaab\nc',
        inlineEdits: false,
      );

      expect(result.rows.map((r) => r.kind), [
        DiffRowKind.equal,
        DiffRowKind.modify,
        DiffRowKind.equal,
      ]);
      final row = result.rows[1];
      expect(row.leftText, 'value = aaa');
      expect(row.rightText, 'value = aaab');
      expect(row.leftInline, isEmpty);
      expect(row.rightInline, isEmpty);
    });

    test('inline highlight keeps an operator together', () {
      final result = computeLineDiff('if (a != b) {', 'if (a == b) {');
      final row = result.rows.single;

      expect(
        row.leftText!.substring(
          row.leftInline.single.start,
          row.leftInline.single.end,
        ),
        '!=',
      );
      expect(
        row.rightText!.substring(
          row.rightInline.single.start,
          row.rightInline.single.end,
        ),
        '==',
      );
    });

    test('empty inputs produce no rows and no changes', () {
      final result = computeLineDiff('', '');
      expect(result.rows, isEmpty);
      expect(result.hasChanges, isFalse);
    });

    test('from-empty produces all inserts', () {
      final result = computeLineDiff('', 'x\ny');
      expect(result.rows.map((r) => r.kind), everyElement(DiffRowKind.insert));
      expect(result.addedLines, 2);
    });

    test('CRLF and trailing newline are normalized', () {
      final result = computeLineDiff('a\r\nb\r\n', 'a\nb\n');
      expect(result.hasChanges, isFalse);
      expect(result.rows.length, 2);
    });

    test('re-indented lines are equal by default (trim whitespace)', () {
      final result = computeLineDiff('  foo()', 'foo()');
      expect(result.hasChanges, isFalse);
    });

    test('ignoreTrimWhitespace: false keeps re-indented lines as changes', () {
      final strict = computeLineDiff(
        '  foo()',
        'foo()',
        options: const DiffOptions(ignoreTrimWhitespace: false),
      );
      expect(strict.hasChanges, isTrue);
    });

    test('ignoreWhitespace also collapses internal whitespace runs', () {
      final lenient = computeLineDiff(
        'a  =  b',
        'a = b',
        options: const DiffOptions(ignoreWhitespace: true),
      );
      expect(lenient.hasChanges, isFalse);
    });

    test('inline highlight ignores indentation changes', () {
      final result = computeLineDiff('  value = aaa', '      value = aaab');
      final row = result.rows.single;

      expect(row.kind, DiffRowKind.modify);
      // Only the changed word is highlighted; the leading indent is not.
      final left = row.leftInline.single;
      expect(row.leftText!.substring(left.start, left.end), 'aaa');
      final right = row.rightInline.single;
      expect(row.rightText!.substring(right.start, right.end), 'aaab');
    });

    test('ignoreCase treats case-only changes as equal', () {
      final lenient = computeLineDiff(
        'Hello',
        'hello',
        options: const DiffOptions(ignoreCase: true),
      );
      expect(lenient.hasChanges, isFalse);
    });

    test('blocks group consecutive changes and classify them', () {
      // line1 equal, then 2 edited (similar) lines, then equal -> two modifies.
      final result = computeLineDiff(
        'a\nold line one\nold line two\nz',
        'a\nnew line one\nnew line two\nz',
      );
      expect(result.blocks.length, 1);
      final block = result.blocks.single;
      expect(block.kind, DiffRowKind.modify);
      // Block spans the two modify rows (indices 1..3).
      expect(block.endRow - block.startRow, 2);
      expect(result.modifiedLines, 2);
    });

    test('separate change regions yield separate blocks', () {
      final result = computeLineDiff('a\nb\nc\nd\ne', 'a\nB\nc\nd\nE');
      expect(result.blocks.length, 2);
    });

    test('large input completes quickly', () {
      final left = List.generate(2000, (i) => 'line $i').join('\n');
      final right = List.generate(
        2000,
        (i) => i == 1000 ? 'line 1000 changed' : 'line $i',
      ).join('\n');

      final sw = Stopwatch()..start();
      final result = computeLineDiff(left, right);
      sw.stop();

      // 'line 1000' -> 'line 1000 changed' is similar enough to pair as a modify.
      expect(result.modifiedLines, 1);
      expect(sw.elapsedMilliseconds, lessThan(2000));
    });
  });
}
