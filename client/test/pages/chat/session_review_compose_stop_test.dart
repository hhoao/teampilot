import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_text_controller.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_file_drop_ingestor.dart';
import 'package:teampilot/widgets/compose/compose_chrome.dart';
import 'package:teampilot/widgets/compose/workspace_compose_card.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import '../../support/post_frame_test_harness.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  Future<void> pumpCompose({
    required WidgetTester tester,
    required bool showStop,
    VoidCallback? onStop,
  }) async {
    final textController = ComposeTextController();
    final focusNode = FocusNode();
    addTearDown(textController.dispose);
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: Scaffold(
            body: WorkspaceComposeCard(
              controller: textController,
              focusNode: focusNode,
              hint: 'Continue',
              canSubmit: true,
              onSubmit: () {},
              onChanged: (_) {},
              chrome: BoundComposeChrome(
                identityLabel: 'Team',
                identityIcon: Icons.groups_outlined,
                showStop: showStop,
                onStop: onStop,
              ),
              dropTarget: ComposeFileDropIngestor(
                workspaceRoot: '/tmp',
                onInsertReferences: (_) {},
                usesPosixPaths: false,
              ),
              attachTooltip: 'Attach',
              voiceTooltip: 'Voice',
              voiceCancelTooltip: 'Cancel',
              voiceStopTooltip: 'Stop voice',
              isVoiceListening: false,
              voiceElapsed: Duration.zero,
              voiceSoundLevel: 0,
              onAttach: () {},
              onVoice: () {},
              onVoiceCancel: () {},
              onVoiceStop: () {},
              workspaceRoot: '/tmp',
              skills: const [],
              plugins: const [],
              slashBundle: const ConfigBundle(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows stop icon and tooltip when showStop is true', (
    tester,
  ) async {
    await pumpCompose(tester: tester, showStop: true, onStop: () {});

    expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
    expect(find.byTooltip('Stop generating'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward_rounded), findsNothing);
  });

  testWidgets('tap stop invokes onStop', (tester) async {
    var stopCalls = 0;
    await pumpCompose(
      tester: tester,
      showStop: true,
      onStop: () => stopCalls++,
    );

    await tester.tap(find.byIcon(Icons.stop_rounded));
    await tester.pump();
    expect(stopCalls, 1);
  });

  testWidgets('second tap on stop is ignored while still showing stop', (
    tester,
  ) async {
    var stopCalls = 0;
    await pumpCompose(
      tester: tester,
      showStop: true,
      onStop: () => stopCalls++,
    );

    await tester.tap(find.byIcon(Icons.stop_rounded));
    await tester.tap(find.byIcon(Icons.stop_rounded));
    await tester.pump();
    expect(stopCalls, 1);
  });

  testWidgets('shows send when showStop is false and input has text', (
    tester,
  ) async {
    final textController = ComposeTextController(text: 'hello');
    addTearDown(textController.dispose);
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      RepositoryProvider<HomeStorage>.value(
        value: testHomeStorage,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: Scaffold(
            body: WorkspaceComposeCard(
              controller: textController,
              focusNode: focusNode,
              hint: 'Continue',
              canSubmit: true,
              onSubmit: () {},
              onChanged: (_) {},
              chrome: const BoundComposeChrome(
                identityLabel: 'Team',
                identityIcon: Icons.groups_outlined,
              ),
              dropTarget: ComposeFileDropIngestor(
                workspaceRoot: '/tmp',
                onInsertReferences: (_) {},
                usesPosixPaths: false,
              ),
              attachTooltip: 'Attach',
              voiceTooltip: 'Voice',
              voiceCancelTooltip: 'Cancel',
              voiceStopTooltip: 'Stop voice',
              isVoiceListening: false,
              voiceElapsed: Duration.zero,
              voiceSoundLevel: 0,
              onAttach: () {},
              onVoice: () {},
              onVoiceCancel: () {},
              onVoiceStop: () {},
              workspaceRoot: '/tmp',
              skills: const [],
              plugins: const [],
              slashBundle: const ConfigBundle(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.arrow_upward_rounded), findsOneWidget);
    expect(find.byIcon(Icons.mic_none_outlined), findsNothing);
    expect(find.byIcon(Icons.stop_rounded), findsNothing);
  });

  testWidgets('shows voice when showStop is false and input is empty', (
    tester,
  ) async {
    await pumpCompose(tester: tester, showStop: false);

    expect(find.byIcon(Icons.mic_none_outlined), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward_rounded), findsNothing);
    expect(find.byIcon(Icons.stop_rounded), findsNothing);
  });
}
