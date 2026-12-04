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
}
