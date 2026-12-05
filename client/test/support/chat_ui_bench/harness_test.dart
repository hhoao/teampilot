import 'package:ai_message_core/ai_message_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  testWidgets('mounts the real thread and renders a user message', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final runtime = ExternalStoreAiThreadRuntime()
      ..setMessages(const [
        AiMessage(
          id: 'm0',
          role: AiRole.user,
          parts: [AiTextPart(text: 'hello harness')],
        ),
      ]);

    await tester.pumpWidget(ChatBenchHarness(runtime: runtime));
    await tester.pump();

    expect(find.textContaining('hello harness'), findsWidgets);
  });
}
