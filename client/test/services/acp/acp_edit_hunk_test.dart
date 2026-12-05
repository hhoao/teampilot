import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/acp/acp_edit_hunk.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

void main() {
  test('a single changed line becomes context + remove + add', () {
    final hunk = acpEditHunkFromDiffs(const [
      ToolDiffSnapshot(
        path: '/w/a.txt',
        oldText: 'one\ntwo\nthree',
        newText: 'one\nTWO\nthree',
      ),
    ]);

    expect(hunk, isNotNull);
    expect(hunk!.path, '/w/a.txt');
    expect(hunk.addedCount, 1);
    expect(hunk.removedCount, 1);
    expect(
      hunk.lines.map((line) => (line.kind, line.text)),
      [
        (AiEditLineKind.context, 'one'),
        (AiEditLineKind.remove, 'two'),
        (AiEditLineKind.add, 'TWO'),
        (AiEditLineKind.context, 'three'),
      ],
    );
  });

  test('a created file renders every line as an addition', () {
    final hunk = acpEditHunkFromDiffs(const [
      ToolDiffSnapshot(path: '/w/new.txt', newText: 'alpha\nbeta'),
    ]);

    expect(hunk!.addedCount, 2);
    expect(hunk.removedCount, 0);
    expect(hunk.lines.every((line) => line.kind == AiEditLineKind.add), isTrue);
  });

  test('identical content produces no edit card', () {
    final hunk = acpEditHunkFromDiffs(const [
      ToolDiffSnapshot(path: '/w/a.txt', oldText: 'same', newText: 'same'),
    ]);

    expect(hunk, isNull);
  });

  test('a change deep in a large file keeps a window around it', () {
    final oldLines = [for (var i = 0; i < 1200; i++) 'line $i'];
    final newLines = [...oldLines]..[1000] = 'changed';

    final hunk = acpEditHunkFromDiffs([
      ToolDiffSnapshot(
        path: '/w/big.txt',
        oldText: oldLines.join('\n'),
        newText: newLines.join('\n'),
      ),
    ]);

    expect(hunk!.lines.length, lessThanOrEqualTo(500));
    expect(hunk.lines.any((line) => line.text == 'changed'), isTrue);
    expect(hunk.lines.first.text, isNot('line 0'));
  });

  test('trailing context stops a few lines after the last change', () {
    final oldLines = [for (var i = 0; i < 300; i++) 'line $i'];
    final newLines = [...oldLines]..[1] = 'changed';

    final hunk = acpEditHunkFromDiffs([
      ToolDiffSnapshot(
        path: '/w/head.txt',
        oldText: oldLines.join('\n'),
        newText: newLines.join('\n'),
      ),
    ]);

    // One context before, the change, then three context after — not the tail.
    expect(hunk!.lines.length, 6);
    expect(hunk.lines.first.text, 'line 0');
    expect(hunk.lines.last.text, 'line 4');
  });

  test('each diff becomes its own hunk in file order', () {
    final hunks = acpEditHunksFromDiffs(const [
      ToolDiffSnapshot(path: '/w/a.txt', oldText: 'one', newText: 'ONE'),
      ToolDiffSnapshot(path: '/w/b.txt', newText: 'fresh'),
      ToolDiffSnapshot(path: '   ', oldText: 'x', newText: 'y'),
      ToolDiffSnapshot(path: '/w/c.txt', oldText: 'same', newText: 'same'),
    ]);

    expect(hunks.map((hunk) => hunk.path), ['/w/a.txt', '/w/b.txt']);
    expect(hunks.first.addedCount, 1);
    expect(hunks.last.addedCount, 1);
  });

  test('a modify-heavy hunk never exceeds the encoded-line cap', () {
    final oldLines = [for (var i = 0; i < 600; i++) 'old $i'];
    final newLines = [
      for (var i = 0; i < 600; i++) i < 400 ? 'new $i' : 'old $i',
    ];

    final hunk = acpEditHunkFromDiffs([
      ToolDiffSnapshot(
        path: '/w/big.txt',
        oldText: oldLines.join('\n'),
        newText: newLines.join('\n'),
      ),
    ]);

    // 400 modify rows would emit 800 lines; the cap must hold at 500.
    expect(hunk!.lines.length, lessThanOrEqualTo(500));
    expect(hunk.lines.length, greaterThan(400));
    // Counts still describe the whole file, not the capped window.
    expect(hunk.addedCount, 400);
    expect(hunk.removedCount, 400);
  });

  test('small diffs stay on the calling isolate', () {
    expect(
      acpDiffsNeedOffload(const [
        ToolDiffSnapshot(path: '/w/a.txt', oldText: 'one', newText: 'two'),
      ]),
      isFalse,
    );
  });

  test('a large diff asks for the worker isolate', () {
    final big = List.filled(1200, 'x' * 40).join('\n');
    expect(
      acpDiffsNeedOffload([ToolDiffSnapshot(path: '/w/big.txt', newText: big)]),
      isTrue,
    );
  });

  test('the off-isolate path returns the same hunks', () async {
    final hunks = await acpEditHunksOffIsolate(const [
      ToolDiffSnapshot(
        path: '/w/a.txt',
        oldText: 'one\ntwo\nthree',
        newText: 'one\nTWO\nthree',
      ),
    ]);

    expect(hunks.single.path, '/w/a.txt');
    expect(hunks.single.addedCount, 1);
    expect(hunks.single.lines.map((line) => (line.kind, line.text)), [
      (AiEditLineKind.context, 'one'),
      (AiEditLineKind.remove, 'two'),
      (AiEditLineKind.add, 'TWO'),
      (AiEditLineKind.context, 'three'),
    ]);
  });
}
