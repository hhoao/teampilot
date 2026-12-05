import 'package:ai_message_core/ai_message_core.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:test/test.dart';

void main() {
  test('a part-carried edit hunk wins over tool-arg codecs', () {
    const hunk = AiEditHunk(
      path: '/w/a.txt',
      lines: [
        AiEditLine(kind: AiEditLineKind.add, text: 'x', lineNumber: 1),
      ],
      addedCount: 1,
      removedCount: 0,
      startLine: 1,
    );
    const resolver = ConfigurableAiEditToolTargetResolver(codecs: []);

    final target = resolver.resolve(
      const AiToolCallPart(
        toolCallId: 't1',
        toolName: 'edit',
        editHunk: hunk,
      ),
    );

    expect(target?.hunk, same(hunk));
  });
}
