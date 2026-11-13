/// Acceptance test for opening a session whose assistant turn is huge
/// (issue #252: a 1229-part turn took ~1466 ms to build in one frame).
///
/// This test is a *structural* acceptance test: it asserts how much the
/// viewport mounts on the open frame and that the rest arrives incrementally
/// after the fill gate opens. It deliberately makes no wall-clock assertions —
/// frame timing is machine dependent and is verified manually with the
/// profiling procedure below.
///
/// Manual profiling acceptance (must be run on a real device in profile mode;
/// the numbers below are the target, not a result recorded by this test):
///
/// 1. Close other session tabs, open the session that contains the oversized
///    turn (issue #252 repro session `369c4e16`).
/// 2. `flutter run --profile --dart-define=PERF_DRIVER=true`, then capture a
///    trace with `dart run tool/dump_live_perf.dart`.
/// 3. `dart run tool/analyze_performance_json.dart <json> --sections
///    --tree-top 20` and confirm:
///    - the max build on the open frames is < 300 ms (target; #252 was
///      1466 ms);
///    - no single frame mounts more than one new chunk (inspect the
///      `chunkMessageBuilder` call distribution / per-frame mount count);
///    - the UI is interactive after the first frame (scroll/tap do not lose
///      input).
@Tags(['integration'])
library;

import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AiMessage _realisticBigMessage() {
  final parts = <AiMessagePart>[];
  for (var i = 0; i < 399; i++) {
    parts.add(AiReasoningPart(text: 'reasoning $i ' * 40));
  }
  for (var i = 0; i < 572; i++) {
    parts.add(AiToolCallPart(toolCallId: 't$i', toolName: 'Read'));
  }
  for (var i = 0; i < 258; i++) {
    parts.add(AiTextPart(text: 'prose paragraph $i ' * 20));
  }
  return AiMessage(id: 'a0', role: AiRole.assistant, parts: parts);
}

void main() {
  testWidgets('1229-part turn opens without mounting it whole', (tester) async {
    final controller = ScrollController();
    final allowFill = ValueNotifier(false);
    var built = 0;
    await tester.pumpWidget(MaterialApp(
      home: SizedBox(
        height: 800,
        child: SingleChildScrollView(
          controller: controller,
          child: ValueListenableBuilder<bool>(
            valueListenable: allowFill,
            builder: (_, allow, __) => VirtualThreadViewport(
              messages: [
                const AiMessage(id: 'u0', role: AiRole.user, parts: [AiTextPart(text: 'hi')]),
                _realisticBigMessage(),
              ],
              scrollController: controller,
              anchorEnd: true,
              overscan: 5,
              estimateHeight: 100,
              mountTurns: true,
              fillDataWindow: true,
              allowFill: allow,
              suppressMeasureScrollCorrection: true,
              messageBuilder: (_, m) => SizedBox(height: 100, child: Text(m.id)),
              chunkMessageBuilder: (_, m, range) {
                built++;
                return SizedBox(height: 200, child: Text('${m.id}:${range.start}'));
              },
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(built, lessThanOrEqualTo(4), reason: 'first frames are viewport + 1 chunk');
    expect(built, lessThan(10), reason: 'must not mount 1229 parts as one turn');

    allowFill.value = true;
    final chunks = buildMessageChunks([_realisticBigMessage()]);
    for (var i = 0; i < chunks.length + 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(built, greaterThanOrEqualTo(chunks.length - 1));
  });
}
