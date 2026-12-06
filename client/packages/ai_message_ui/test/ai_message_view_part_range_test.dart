import 'package:ai_message_core/ai_message_core.dart';
import 'package:ai_message_ui/ai_message_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _harness(AiMessage message, AiPartRange? range) {
  return MaterialApp(
    theme: ThemeData(extensions: [AiMessageTheme.test()]),
    home: Scaffold(
      body: SingleChildScrollView(
        child: AiMessageView(
          message: message,
          showActionBar: true,
          actionBarReveal: AiActionBarReveal.always,
          timestampText: '10:00',
          partRange: range,
        ),
      ),
    ),
  );
}

void main() {
  const message = AiMessage(
    id: 'a0',
    role: AiRole.assistant,
    parts: [
      AiTextPart(text: 'one'),
      AiTextPart(text: 'two'),
      AiTextPart(text: 'three'),
    ],
  );

  testWidgets('renders only the requested parts', (tester) async {
    await tester.pumpWidget(
      _harness(message, const AiPartRange(start: 1, end: 3)),
    );
    await tester.pump();
    final parts = tester.widget<AiMessageParts>(find.byType(AiMessageParts));
    expect((parts.parts.first as AiTextPart).text, 'two');
    expect((parts.parts.last as AiTextPart).text, 'three');
    expect(find.text('one'), findsNothing);
  });

  testWidgets('action bar and bottom gap only on the last slice', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(message, const AiPartRange(start: 0, end: 1)),
    );
    await tester.pump();
    expect(find.text('10:00'), findsNothing);

    await tester.pumpWidget(
      _harness(message, const AiPartRange(start: 2, end: 3)),
    );
    await tester.pump();
    expect(find.text('10:00'), findsOneWidget);
  });

  testWidgets('null and full ranges render the whole message with chrome', (
    tester,
  ) async {
    await tester.pumpWidget(_harness(message, null));
    await tester.pump();
    expect(find.text('one'), findsOneWidget);
    expect(find.text('10:00'), findsOneWidget);
  });

  testWidgets('contiguous slices reconstruct the unsliced layout', (
    tester,
  ) async {
    Future<double> heightOf(AiPartRange? range) async {
      await tester.pumpWidget(_harness(message, range));
      await tester.pump();
      return tester.getSize(find.byType(AiMessageView)).height;
    }

    final whole = await heightOf(null);
    final first = await heightOf(const AiPartRange(start: 0, end: 1));
    final middle = await heightOf(const AiPartRange(start: 1, end: 2));
    final last = await heightOf(const AiPartRange(start: 2, end: 3));

    // Each continuation slice re-adds the inter-part gap on top; only the last
    // slice adds the message gap below. The three slices must therefore stack
    // into exactly the unsliced height.
    expect(first + middle + last, closeTo(whole, 0.01));
  });

  testWidgets('status banner only on the first slice', (tester) async {
    const incomplete = AiMessage(
      id: 'a1',
      role: AiRole.assistant,
      status: AiMessageStatus.cancelled,
      parts: [AiTextPart(text: 'one'), AiTextPart(text: 'two')],
    );

    await tester.pumpWidget(
      _harness(incomplete, const AiPartRange(start: 1, end: 2)),
    );
    await tester.pump();
    expect(find.text('Message cancelled'), findsNothing);

    await tester.pumpWidget(_harness(incomplete, null));
    await tester.pump();
    expect(find.text('Message cancelled'), findsOneWidget);
  });

  testWidgets('offsets render only their own characters of a text part', (
    tester,
  ) async {
    const long = AiMessage(
      id: 'a2',
      role: AiRole.assistant,
      parts: [AiTextPart(text: 'alpha beta gamma')],
    );
    await tester.pumpWidget(
      _harness(
        long,
        const AiPartRange(start: 0, end: 1, startOffset: 6, endOffset: 10),
      ),
    );
    await tester.pump();
    final parts = tester.widget<AiMessageParts>(find.byType(AiMessageParts));
    expect((parts.parts.single as AiTextPart).text, 'beta');
  });

  testWidgets('chrome ignores slices that end or continue inside a part', (
    tester,
  ) async {
    const incomplete = AiMessage(
      id: 'a3',
      role: AiRole.assistant,
      status: AiMessageStatus.cancelled,
      parts: [AiTextPart(text: 'one two three four')],
    );

    // Head slice: banner, no action bar.
    await tester.pumpWidget(
      _harness(incomplete, const AiPartRange(start: 0, end: 1, endOffset: 8)),
    );
    await tester.pump();
    expect(find.text('Message cancelled'), findsOneWidget);
    expect(find.text('10:00'), findsNothing);

    // Middle slice: no banner, no action bar.
    await tester.pumpWidget(
      _harness(
        incomplete,
        const AiPartRange(start: 0, end: 1, startOffset: 8, endOffset: 14),
      ),
    );
    await tester.pump();
    expect(find.text('Message cancelled'), findsNothing);
    expect(find.text('10:00'), findsNothing);

    // Tail slice: action bar, banner stays with the head.
    await tester.pumpWidget(
      _harness(
        incomplete,
        const AiPartRange(start: 0, end: 1, startOffset: 14),
      ),
    );
    await tester.pump();
    expect(find.text('Message cancelled'), findsNothing);
    expect(find.text('10:00'), findsOneWidget);
  });
}
