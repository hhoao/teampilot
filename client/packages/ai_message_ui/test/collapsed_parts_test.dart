import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('collapsed tool mounts no args body', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiToolCallPartView(
            part: AiToolCallPart(
              toolCallId: '1',
              toolName: 'Bash',
              status: AiToolCallStatus.complete,
              argsText: '{"x":1}',
            ),
          ),
        ),
      ),
    );
    // The fold wrapper stays mounted (zero height) so the body can ease open.
    expect(tester.getSize(find.byType(AiCollapsibleBody)).height, 0);
    expect(find.textContaining('{'), findsNothing);
    expect(find.byType(Flexible), findsNothing);
    expect(find.byType(InkWell), findsNothing);
    expect(find.byType(AnimatedScale), findsNothing);
  });

  testWidgets('collapsed reasoning has no markdown body', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiReasoningPartView(
            part: const AiReasoningPart(text: 'secret thoughts'),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(AiCollapsibleBody)).height, 0);
    expect(find.text('secret thoughts'), findsNothing);
    expect(find.byType(InkWell), findsNothing);
    expect(find.byType(AnimatedScale), findsNothing);
  });

  testWidgets('collapsed tool with result has no result panel', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiToolCallPartView(
            part: AiToolCallPart(
              toolCallId: '1',
              toolName: 'Bash',
              status: AiToolCallStatus.complete,
              argsText: '{"x":1}',
              result: 'stdout line',
            ),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(AiCollapsibleBody)).height, 0);
    expect(find.text('Result:'), findsNothing);
    expect(find.textContaining('stdout line'), findsNothing);
  });

  testWidgets('collapsed tool group has no nested tool bodies', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiToolGroupView(
            tools: const [
              AiToolCallPart(
                toolCallId: '1',
                toolName: 'Read',
                argsText: '{"path":"/secret"}',
              ),
              AiToolCallPart(
                toolCallId: '2',
                toolName: 'Grep',
                argsText: '{"pattern":"token"}',
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.textContaining('Used 2 tools'), findsOneWidget);
    expect(tester.getSize(find.byType(AiCollapsibleBody)).height, 0);
    expect(find.textContaining('Used tool:'), findsNothing);
    expect(find.textContaining('/secret'), findsNothing);
    expect(find.textContaining('token'), findsNothing);
  });
}
