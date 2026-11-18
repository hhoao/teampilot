import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AiPartRange is a value type with a half-open length', () {
    const a = AiPartRange(start: 2, end: 5);
    expect(a.length, 3);
    expect(a.isEmpty, isFalse);
    expect(a, const AiPartRange(start: 2, end: 5));
    expect(a.hashCode, const AiPartRange(start: 2, end: 5).hashCode);
    expect(a, isNot(const AiPartRange(start: 2, end: 6)));
  });

  test('offsets distinguish slices of the same part', () {
    const head = AiPartRange(start: 0, end: 1, endOffset: 40);
    const tail = AiPartRange(start: 0, end: 1, startOffset: 40);
    const whole = AiPartRange(start: 0, end: 1);
    expect(head, isNot(tail));
    expect(head, isNot(whole));
    expect(head.startsAtMessageStart, isTrue);
    expect(tail.startsAtMessageStart, isFalse);
    expect(whole.startsAtMessageStart, isTrue);
  });

  test('grouped node part counts cover every part exactly once', () {
    final parts = <AiMessagePart>[
      const AiReasoningPart(text: 'r1'),
      const AiReasoningPart(text: 'r2'),
      const AiToolCallPart(toolCallId: 't1', toolName: 'Read'),
      const AiTextPart(text: 'answer'),
      const AiToolCallPart(toolCallId: 't2', toolName: 'Bash'),
    ];
    final nodes = groupMessageParts(parts);
    expect(nodes.fold<int>(0, (sum, n) => sum + n.partCount), parts.length);
    expect(nodes.first.partCount, 3); // reasoning + tool fold into one chain
    expect(nodes[1].partCount, 1); // text
    expect(nodes.last.partCount, 1); // single tool after text
  });
}
