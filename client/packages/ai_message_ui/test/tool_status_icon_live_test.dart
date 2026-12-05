import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';

Widget _wrap(AiToolCallPart part, {required bool liveTurn}) => MaterialApp(
  home: Scaffold(
    body: AiMessageStreamingScope(
      streaming: true,
      liveTurn: liveTurn,
      child: AiToolCallPartView(part: part),
    ),
  ),
);

void main() {
  const incomplete = AiToolCallPart(toolCallId: 't1', toolName: 'SomeTool');

  testWidgets('incomplete tool spins while the turn is live', (tester) async {
    await tester.pumpWidget(_wrap(incomplete, liveTurn: true));
    await tester.pump();

    expect(find.byType(TpIndeterminateSpinner), findsOneWidget);
    expect(
      tester.getSize(find.byType(TpIndeterminateSpinner)),
      const Size(14, 14),
    );
    expect(find.byIcon(Icons.highlight_off), findsNothing);
    expect(
      find.textContaining('Running tool', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('incomplete tool settles after the turn ends', (tester) async {
    await tester.pumpWidget(_wrap(incomplete, liveTurn: false));
    await tester.pump();

    expect(find.byType(TpIndeterminateSpinner), findsNothing);
    expect(find.byIcon(Icons.highlight_off), findsOneWidget);
    expect(
      find.textContaining('Used tool', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('completed tool stays settled during a live turn', (tester) async {
    const complete = AiToolCallPart(
      toolCallId: 't2',
      toolName: 'SomeTool',
      status: AiToolCallStatus.complete,
      result: 'ok',
    );
    await tester.pumpWidget(_wrap(complete, liveTurn: true));
    await tester.pump();

    expect(find.byType(TpIndeterminateSpinner), findsNothing);
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
  });
}
