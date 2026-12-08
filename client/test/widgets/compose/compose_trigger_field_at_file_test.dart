import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_text_controller.dart';
import 'package:teampilot/services/commands/command_bus.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/search/workspace_search_indexes.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/widgets/compose/compose_trigger_field.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../support/post_frame_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late ComposeTextController controller;
  late FocusNode focusNode;

  setUp(() {
    setUpTestAppStorage();
    root = Directory.systemTemp.createTempSync('compose_at_');
    Directory(p.join(root.path, 'lib')).createSync(recursive: true);
    File(p.join(root.path, 'main.dart')).writeAsStringSync('');
    File(p.join(root.path, 'lib', 'widget.dart')).writeAsStringSync('');
    controller = ComposeTextController();
    focusNode = FocusNode();
  });

  tearDown(() {
    controller.dispose();
    focusNode.dispose();
    root.deleteSync(recursive: true);
  });

  Future<void> pumpField(WidgetTester tester) async {
    final indexes = WorkspaceSearchIndexes(
      storage: testHomeStorage,
      registry: AgentCatalog.instance,
    );
    await tester.pumpWidget(
      MultiRepositoryProvider(
        providers: [
          RepositoryProvider<CommandBus>.value(value: CommandBus()),
          RepositoryProvider<HomeStorage>.value(value: testHomeStorage),
          RepositoryProvider<WorkspaceSearchIndexes>.value(value: indexes),
        ],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: Scaffold(
            body: ComposeTriggerField(
              controller: controller,
              focusNode: focusNode,
              hint: 'Ask anything',
              enabled: true,
              onChanged: (_) {},
              onSubmit: () {},
              canSubmit: () => true,
              workspaceRoot: root.path,
              skills: const [],
              plugins: const [],
              slashBundle: const ConfigBundle(),
              mutedColor: Colors.black,
              hintColor: Colors.grey,
            ),
          ),
        ),
      ),
    );
    focusNode.requestFocus();
    await tester.pump();
  }

  /// Resolves `@`-mention candidates against the real filesystem, which fake
  /// time does not advance.
  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (finder.evaluate().isNotEmpty) return;
    }
    fail('Timed out waiting for $finder');
  }

  Future<void> type(WidgetTester tester, String text) async {
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    await tester.pump(const Duration(milliseconds: 200));
  }

  testWidgets('the bare @ lists workspace root entries', (tester) async {
    await pumpField(tester);
    await type(tester, '@');
    await waitFor(tester, find.text('@lib/'));

    expect(find.text('@main.dart'), findsOneWidget);
    expect(find.text('@lib/'), findsOneWidget);
  });

  testWidgets('pasting a text ending with @ does not open the picker', (
    tester,
  ) async {
    await pumpField(tester);
    // A one-shot assignment is a paste: the trailing `@` must stay plain and
    // must not open the file menu.
    await type(tester, '总结一下 @main.dart');
    await tester.pumpAndSettle(const Duration(milliseconds: 200));

    expect(find.text('@main.dart'), findsNothing);
    expect(controller.tokenRanges, isEmpty);
  });

  testWidgets('selecting a directory keeps the caret inside the token', (
    tester,
  ) async {
    await pumpField(tester);
    await type(tester, '@');
    await waitFor(tester, find.text('@lib/'));

    await tester.tap(find.text('@lib/'));
    await tester.pump();

    expect(controller.text, '@lib/');
    expect(controller.selection.baseOffset, '@lib/'.length);
  });
}
