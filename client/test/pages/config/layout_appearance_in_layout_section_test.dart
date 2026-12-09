import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/layout_cubit.dart';
import 'package:tp_markdown/tp_markdown.dart' show ContentDisplayMode;
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/pages/config/layout_appearance_in_layout_section.dart';
import 'package:teampilot/models/layout_preferences.dart';
import 'package:teampilot/repositories/layout_repository.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('content display mode selects render and bind to the cubit', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final cubit = LayoutCubit(repository: LayoutRepository(prefs));
    await cubit.load();

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: SingleChildScrollView(
            child: BlocProvider.value(
              value: cubit,
              child: const LayoutAppearanceInLayoutSection(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Section + three mode selectors present, all defaulting to
    // foldFixedHeight ("Fold · fixed height" appears three times).
    expect(find.text('Content display'), findsOneWidget);
    expect(find.text('User messages'), findsOneWidget);
    expect(find.text('Code blocks in chat'), findsOneWidget);
    expect(find.text('Code blocks in file preview'), findsOneWidget);
    expect(find.byType(TpCompactSelect<ContentDisplayMode>), findsNWidgets(3));
    expect(find.text('Fold · fixed height'), findsNWidgets(3));
  });

  testWidgets('tree indent guides switch updates the preference', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final cubit = LayoutCubit(repository: LayoutRepository(prefs));
    await cubit.load();

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: SingleChildScrollView(
            child: BlocProvider.value(
              value: cubit,
              child: const LayoutAppearanceInLayoutSection(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final toggle = find.descendant(
      of: find.ancestor(
        of: find.text('Tree indent guides'),
        matching: find.byType(TpPreferenceRow),
      ),
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(cubit.state.preferences.treeIndentGuidesVisible, isFalse);
    expect(
      prefs.getString('flashskyai.layout.v1'),
      contains('"treeIndentGuidesVisible":false'),
    );
  });

  testWidgets('thinking-process fold section shows all category toggles', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final cubit = LayoutCubit(repository: LayoutRepository(prefs));
    await cubit.load();

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: SingleChildScrollView(
            child: BlocProvider.value(
              value: cubit,
              child: const LayoutAppearanceInLayoutSection(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Fold into thinking process'), findsOneWidget);
    // 12 categories + the 3 cot expand switches + the auto-open subagent
    // preview switch + the floating preview tab switch + the restore terminal
    // tabs switch + the tree indent guides switch = 19 Switch widgets.
    expect(find.byType(Switch), findsNWidgets(19));
    final switches = tester.widgetList<Switch>(find.byType(Switch)).toList();
    // 9 workhorse + task categories default to folded (on); interaction
    // categories (subagent / ask user / plan) and the two inner cot
    // switches plus auto-open subagent preview default off. The
    // latest-message cot switch, the floating preview tab switch, and the
    // tree indent guides switch default on (12); restore terminal tabs
    // defaults off, so the count is 12.
    final onCount = switches.where((s) => s.value).length;
    expect(onCount, 12);

    // Restore-terminal-tabs switch defaults off and writes to the cubit.
    final restoreSwitch = find.descendant(
      of: find.ancestor(
        of: find.text('Restore terminal tabs'),
        matching: find.byType(TpPreferenceRow),
      ),
      matching: find.byType(Switch),
    );
    expect(restoreSwitch, findsOneWidget);
    expect(tester.widget<Switch>(restoreSwitch).value, isFalse);
    await tester.ensureVisible(restoreSwitch);
    await tester.pumpAndSettle();
    await tester.tap(restoreSwitch);
    await tester.pumpAndSettle();
    expect(cubit.state.preferences.restoreTerminalSessions, isTrue);
  });

  testWidgets(
    'commit file diff mode defaults to tab and can switch to inline',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final cubit = LayoutCubit(repository: LayoutRepository(prefs));
      await cubit.load();

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          locale: const Locale('en'),
          home: Scaffold(
            body: SingleChildScrollView(
              child: BlocProvider.value(
                value: cubit,
                child: const LayoutAppearanceInLayoutSection(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        cubit.state.preferences.gitCommitFileOpenMode,
        GitCommitFileOpenMode.tab,
      );
      final row = find.ancestor(
        of: find.text('Commit file diff'),
        matching: find.byType(TpPreferenceRow),
      );
      expect(row, findsOneWidget);
      final select = find.descendant(
        of: row,
        matching: find.byType(TpSelect<GitCommitFileOpenMode>),
      );
      await tester.ensureVisible(select);
      await tester.pumpAndSettle();
      await tester.tap(select);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Inline').last);
      await tester.pumpAndSettle();
      expect(
        cubit.state.preferences.gitCommitFileOpenMode,
        GitCommitFileOpenMode.inline,
      );
    },
  );
}
