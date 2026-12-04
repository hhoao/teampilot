import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_chat_landing_palette.dart';
import 'package:teampilot/widgets/compose/compose_selection_tag.dart';

void main() {
  testWidgets('shows the label and fires onClear from the close icon', (
    tester,
  ) async {
    var cleared = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ComposeSelectionTag(
              palette: WorkspaceChatLandingPalette(
                Theme.of(context).colorScheme,
              ),
              icon: Icons.psychology_outlined,
              label: 'Reviewer',
              clearTooltip: 'Cancel',
              onClear: () => cleared++,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Reviewer'), findsOneWidget);
    expect(find.byIcon(Icons.psychology_outlined), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded));
    expect(cleared, 1);
  });
}
