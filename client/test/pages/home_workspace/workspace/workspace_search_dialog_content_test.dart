import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';

import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_search_content_section.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_search_dialog.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_search_widgets.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/search/multi_root_content_search.dart';
import 'package:teampilot/services/search/workspace_search_indexes.dart';

import '../../../support/post_frame_test_harness.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

void main() {
  late Directory fixture;

  setUp(() {
    fixture = Directory.systemTemp.createTempSync('tp_dialog_content_');
    File('${fixture.path}/a.dart').writeAsStringSync('hello world\n');
    File('${fixture.path}/b.txt').writeAsStringSync('hello text\n');
  });

  tearDown(() {
    if (fixture.existsSync()) fixture.deleteSync(recursive: true);
  });

  AppLocalizations l10nOf(WidgetTester tester) =>
      tester.element(find.byType(Scaffold)).l10n;

  Widget wrapSection({
    required void Function(String path) onOpenFile,
    String? root,
    List<ContentSearchSlice> extraSlices = const [],
  }) {
    final slices = [
      if (root != null)
        ContentSearchSlice(fs: LocalFilesystem(), root: root, label: 'fixture'),
      ...extraSlices,
    ];
    return MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appLocalizationsSupportedLocales,
      home: Scaffold(
        // Expanded mirrors the dialog's bounded results area (Flexible/Expanded
        // under the dialog shell) so the section's internal shrink-wrapped
        // list can scroll instead of growing unbounded.
        body: Column(
          children: [
            Expanded(
              child: WorkspaceSearchContentSection(
                slices: slices,
                onOpenFile: onOpenFile,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Types a query in the content section, fires the 300ms debounce, then
  /// drains the engine stream.
  ///
  /// The debounce timer, the engine's worker isolate and its chunk delivery all
  /// run in the real zone, which the fake clock behind [WidgetTester.pump]
  /// never advances; the pumps after [WidgetTester.runAsync] render the results
  /// the section emits once its stream completes.
  Future<void> runSearch(WidgetTester tester, String query) async {
    await tester.runAsync(() async {
      await tester.enterText(find.byType(TextField).first, query);
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    await tester.pump();
  }

  testWidgets('content filter runs a real search and lists file:line rows', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrapSection(onOpenFile: (_) {}, root: fixture.path),
    );
    await runSearch(tester, 'hello');
    expect(find.textContaining('a.dart:1'), findsOneWidget);
    expect(find.textContaining('b.txt:1'), findsOneWidget);
    // The line preview is the row's relative-path subtitle.
    expect(find.text('hello world'), findsOneWidget);
    expect(find.text('hello text'), findsOneWidget);
    // Single slice: no group header (headers only appear for >1 slice).
    expect(find.text('fixture'), findsNothing);
  });

  testWidgets('two roots render both directories behind group headers', (
    tester,
  ) async {
    final fixture2 = Directory.systemTemp.createTempSync('tp_dialog_content2_');
    addTearDown(() {
      if (fixture2.existsSync()) fixture2.deleteSync(recursive: true);
    });
    File('${fixture2.path}/c.md').writeAsStringSync('hello moon\n');
    await tester.pumpWidget(
      wrapSection(
        onOpenFile: (_) {},
        root: fixture.path,
        extraSlices: [
          ContentSearchSlice(
            fs: LocalFilesystem(),
            root: fixture2.path,
            label: 'fixture2',
          ),
        ],
      ),
    );
    await runSearch(tester, 'hello');
    // Both directories' rows render.
    expect(find.textContaining('a.dart:1'), findsOneWidget);
    expect(find.textContaining('c.md:1'), findsOneWidget);
    // A group header per slice appears once there is more than one slice.
    expect(find.text('fixture'), findsOneWidget);
    expect(find.text('fixture2'), findsOneWidget);
  });

  testWidgets('a failing slice is isolated from the healthy one', (
    tester,
  ) async {
    // A root that does not exist on the local filesystem makes the Rust
    // engine's runner fail while the fixture slice keeps streaming matches.
    final goneRoot =
        '${Directory.systemTemp.createTempSync('tp_dialog_gone_').path}/gone';
    Directory(goneRoot).parent.deleteSync(recursive: true);
    await tester.pumpWidget(
      wrapSection(
        onOpenFile: (_) {},
        root: fixture.path,
        extraSlices: [
          ContentSearchSlice(
            fs: LocalFilesystem(),
            root: goneRoot,
            label: 'gone',
          ),
        ],
      ),
    );
    await runSearch(tester, 'hello');
    // The healthy slice's rows still render.
    expect(find.textContaining('a.dart:1'), findsOneWidget);
    expect(find.textContaining('b.txt:1'), findsOneWidget);
    // The failing slice gets its own error row — even though the other slice
    // matched — and the global error row stays hidden (not all slices failed).
    expect(find.textContaining('Search failed'), findsOneWidget);
    expect(find.text(l10nOf(tester).workspace.searchError), findsNothing);
  });

  testWidgets('all slices failing shows the global error row', (tester) async {
    final goneRoot =
        '${Directory.systemTemp.createTempSync('tp_dialog_gone_').path}/gone';
    Directory(goneRoot).parent.deleteSync(recursive: true);
    await tester.pumpWidget(wrapSection(onOpenFile: (_) {}, root: goneRoot));
    final l10n = l10nOf(tester);
    await runSearch(tester, 'hello');
    // Every slice failed: the global error row replaces the per-slice rows,
    // matching the pre-multi-root single-root behavior.
    expect(find.text(l10n.workspace.searchError), findsOneWidget);
    expect(find.text(l10n.workspace.searchNoResults), findsNothing);
  });

  testWidgets('tapping a content row invokes onOpenFile with the file path', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(
      wrapSection(onOpenFile: opened.add, root: fixture.path),
    );
    await runSearch(tester, 'hello');
    // Tap the row that renders the a.dart name — the row's own onOpenFile
    // callback carries that row's match path, so the hit test is unambiguous.
    final rowFinder = find.ancestor(
      of: find.textContaining('a.dart:1'),
      matching: find.byType(WorkspaceSearchFileRow),
    );
    await tester.tap(rowFinder.first);
    await tester.pumpAndSettle();
    expect(opened, hasLength(1));
    expect(opened.single, endsWith('a.dart'));
  });

  testWidgets('empty query shows the empty hint', (tester) async {
    await tester.pumpWidget(
      wrapSection(onOpenFile: (_) {}, root: fixture.path),
    );
    final l10n = l10nOf(tester);
    expect(find.text(l10n.workspace.searchEmptyHint), findsOneWidget);

    await runSearch(tester, 'hello');
    expect(find.textContaining('a.dart:1'), findsOneWidget);

    await runSearch(tester, '');
    expect(find.text(l10n.workspace.searchEmptyHint), findsOneWidget);
    expect(find.textContaining('a.dart:1'), findsNothing);
  });

  testWidgets('empty slices list shows no results, not the error row', (
    tester,
  ) async {
    // Zero slices is a vacuous "every slice failed" — it must render the
    // no-results hint, matching the cubit's guarded predicate.
    await tester.pumpWidget(wrapSection(onOpenFile: (_) {}, root: null));
    final l10n = l10nOf(tester);
    await runSearch(tester, 'hello');
    expect(find.text(l10n.workspace.searchNoResults), findsOneWidget);
    expect(find.text(l10n.workspace.searchError), findsNothing);
  });

  testWidgets('query with surrounding whitespace is trimmed before searching', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrapSection(onOpenFile: (_) {}, root: fixture.path),
    );
    await runSearch(tester, '  hello  ');
    expect(find.textContaining('a.dart:1'), findsOneWidget);
    expect(find.textContaining('b.txt:1'), findsOneWidget);
  });

  testWidgets('whitespace-only query shows the empty hint', (tester) async {
    await tester.pumpWidget(
      wrapSection(onOpenFile: (_) {}, root: fixture.path),
    );
    final l10n = l10nOf(tester);
    await runSearch(tester, '   ');
    expect(find.text(l10n.workspace.searchEmptyHint), findsOneWidget);
    expect(find.byType(WorkspaceSearchFileRow), findsNothing);
  });

  testWidgets('results are capped at 500 with a truncation hint', (
    tester,
  ) async {
    File(
      '${fixture.path}/big.txt',
    ).writeAsStringSync(List.generate(600, (i) => 'match line $i\n').join());
    await tester.pumpWidget(
      wrapSection(onOpenFile: (_) {}, root: fixture.path),
    );
    final l10n = l10nOf(tester);
    await runSearch(tester, 'match');
    // The lazy list only builds visible rows; the cap keeps that extent
    // bounded. Scroll to the tail to reveal the truncation hint. The first
    // Scrollable is the TextField's own; the results list is the last.
    final resultsList = find.byType(Scrollable).last;
    await tester.dragUntilVisible(
      find.text(l10n.workspace.searchTruncated),
      resultsList,
      const Offset(0, -1000),
    );
    expect(find.text(l10n.workspace.searchTruncated), findsOneWidget);
    // The engine stopped at the 500th match: the last row is big.txt:500 and
    // no later line exists.
    expect(find.textContaining('big.txt:500'), findsWidgets);
    expect(find.textContaining('big.txt:501'), findsNothing);
  });

  testWidgets('invalid regex shows the error row instead of crashing', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrapSection(onOpenFile: (_) {}, root: fixture.path),
    );
    final l10n = l10nOf(tester);
    await runSearch(tester, '[unclosed');
    expect(tester.takeException(), isNull);
    expect(find.text(l10n.workspace.searchError), findsOneWidget);
    expect(find.text(l10n.workspace.searchNoResults), findsNothing);
  });

  testWidgets(
    'dialog content filter shows only the content section; all hides it',
    (tester) async {
      setUpTestAppStorage();
      addTearDown(tearDownTestAppStorage);
      final workspace = Workspace(
        workspaceId: 'ws-content',
        folders: [WorkspaceFolder(path: fixture.path)],
        createdAt: 0,
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: Scaffold(
            body: WorkspaceSearchDialog(
              workspace: workspace,
              sessions: const [],
              indexes: WorkspaceSearchIndexes(
                registry: AgentCatalog.instance,
                storage: testHomeStorage,
              ),
              slices: [
                ContentSearchSlice(
                  fs: LocalFilesystem(),
                  root: fixture.path,
                  label: 'fixture',
                ),
              ],
              emptyTitleFallback: 'New Chat',
              onOpenSession: (_) async {},
              onOpenFile: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final l10n = l10nOf(tester);

      // All mode: no content section.
      expect(find.byType(WorkspaceSearchContentSection), findsNothing);

      await tester.tap(find.text(l10n.workspace.searchContent));
      await tester.pumpAndSettle();
      expect(find.byType(WorkspaceSearchContentSection), findsOneWidget);
      // Content mode is exclusive: no conversation/file sections are shown.
      expect(find.byType(ListView), findsNothing);

      await tester.tap(find.text(l10n.workspace.searchFilterAll));
      await tester.pumpAndSettle();
      expect(find.byType(WorkspaceSearchContentSection), findsNothing);
    },
  );

  testWidgets('content search field uses the pill decoration', (tester) async {
    await tester.pumpWidget(wrapSection(onOpenFile: (_) {}));

    final field = tester.widget<TextField>(find.byType(TextField).first);
    final border = field.decoration!.enabledBorder! as OutlineInputBorder;
    expect(
      border.borderRadius,
      const BorderRadius.all(Radius.circular(tpSearchPillRadius)),
    );
  });
}
