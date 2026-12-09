import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';

import 'package:teampilot/cubits/content_search/content_search_cubit.dart';
import 'package:teampilot/cubits/editor_cubit.dart';
import 'package:teampilot/cubits/floating_workspace/floating_workspace_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_tab.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/layout_preferences.dart';
import 'package:teampilot/services/editor/markdown_view_mode_store.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/search/content_replacer.dart';
import 'package:teampilot/services/search/content_search_runner.dart';
import 'package:teampilot/services/search/multi_root_content_search.dart';
import 'package:teampilot/services/workbench/workbench_editor_opener.dart';
import 'package:teampilot/widgets/find/find_bar_widgets.dart';
import 'package:teampilot/widgets/right_tools/search_panel.dart';
import 'package:teampilot_search/teampilot_search.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

import '../../support/in_memory_filesystem.dart';

/// Runner stub: streams either canned matches or a single error without
/// touching the real search engines.
class _StubRunner extends ContentSearchRunner {
  _StubRunner({this.error}) : super(fs: LocalFilesystem(), root: '');

  final Object? error;

  @override
  Stream<TpSearchMatch> run(TpSearchOptions options) =>
      error != null ? Stream.error(error!) : const Stream.empty();
}

/// Emits canned states so tests can pin exact render windows (the real
/// engine finishes inside one pump on small fixtures).
class _StubbedSearchCubit extends ContentSearchCubit {
  _StubbedSearchCubit()
    : super(
        slices: const [],
        runnerFactory: (_) => throw UnimplementedError(),
        replacerFactory: (_) => throw UnimplementedError(),
      );

  void debugEmitState(ContentSearchState state) => emit(state);
}

void main() {
  late Directory fixture;

  setUp(() {
    fixture = Directory.systemTemp.createTempSync('tp_panel_');
    File('${fixture.path}/a.dart').writeAsStringSync('hello world\n');
    File('${fixture.path}/b.dart').writeAsStringSync('nothing\n');
  });

  tearDown(() => fixture.deleteSync(recursive: true));

  List<ContentSearchSlice> buildSlices() => [
    ContentSearchSlice(
      fs: LocalFilesystem(),
      root: fixture.path,
      label: 'tp_panel_',
    ),
  ];

  ContentSearchCubit buildCubit() => ContentSearchCubit(
    slices: buildSlices(),
    runnerFactory: (s) => ContentSearchRunner(fs: s.fs, root: s.root),
    replacerFactory: (s) => ContentReplacer(fs: s.fs),
  );

  Widget wrap(ContentSearchCubit cubit, {WorkspaceSearchPanel? panel}) {
    return MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appLocalizationsSupportedLocales,
      home: BlocProvider.value(
        value: cubit,
        child: Scaffold(
          body:
              panel ??
              WorkspaceSearchPanel(
                workspaceId: 'ws1',
                slices: buildSlices(),
                focusRequest: ValueNotifier<int>(0),
              ),
        ),
      ),
    );
  }

  /// Types a query, fires the debounce, then drains the engine stream.
  ///
  /// The debounce timer, the engine's worker isolate and its chunk delivery all
  /// run in the real zone, which the fake clock behind [WidgetTester.pump]
  /// never advances. The query therefore runs inside [WidgetTester.runAsync]
  /// (waiting for [cubit] to leave the searching state) and the pumps after it
  /// render the emitted results.
  Future<void> runSearch(
    WidgetTester tester,
    String query, {
    ContentSearchCubit? cubit,
  }) async {
    await tester.runAsync(() async {
      await tester.enterText(find.byType(TextField).first, query);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final target = cubit;
      if (target == null) return;
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (target.state.searching && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    await tester.pump();
  }

  testWidgets(
    'entering a query runs a real rust search and renders file rows',
    (tester) async {
      final cubit = buildCubit();
      addTearDown(cubit.close);
      await tester.pumpWidget(wrap(cubit));
      await runSearch(tester, 'hello', cubit: cubit);
      expect(find.textContaining('a.dart'), findsWidgets);
      expect(find.textContaining('hello world'), findsWidgets);
      expect(cubit.state.searching, isFalse);
    },
  );

  testWidgets('multi-root results render one header per directory', (
    tester,
  ) async {
    final dirA = Directory('${fixture.path}/a')..createSync();
    final dirB = Directory('${fixture.path}/b')..createSync();
    File('${dirA.path}/one.dart').writeAsStringSync('needle alpha\n');
    File('${dirB.path}/two.dart').writeAsStringSync('needle bravo\n');

    final slices = [
      ContentSearchSlice(fs: LocalFilesystem(), root: dirA.path, label: 'a'),
      ContentSearchSlice(fs: LocalFilesystem(), root: dirB.path, label: 'b'),
    ];
    final cubit = ContentSearchCubit(
      slices: slices,
      runnerFactory: (s) => ContentSearchRunner(fs: s.fs, root: s.root),
      replacerFactory: (s) => ContentReplacer(fs: s.fs),
    );
    addTearDown(cubit.close);
    await tester.pumpWidget(
      wrap(
        cubit,
        panel: WorkspaceSearchPanel(
          workspaceId: 'ws1',
          slices: slices,
          focusRequest: ValueNotifier<int>(0),
        ),
      ),
    );
    await runSearch(tester, 'needle', cubit: cubit);
    expect(cubit.state.searching, isFalse);
    // Results span two roots: both directory headers render, in slice order.
    expect(find.text('a'), findsOneWidget);
    expect(find.text('b'), findsOneWidget);
    // Rows from both directories are listed under their headers.
    expect(find.textContaining('one.dart'), findsOneWidget);
    expect(find.textContaining('needle alpha'), findsOneWidget);
    expect(find.textContaining('two.dart'), findsOneWidget);
    expect(find.textContaining('needle bravo'), findsOneWidget);
  });

  testWidgets('single-root results render without a directory header', (
    tester,
  ) async {
    final cubit = buildCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(wrap(cubit));
    await runSearch(tester, 'hello', cubit: cubit);
    expect(find.text('tp_panel_'), findsNothing);
    expect(find.textContaining('a.dart'), findsWidgets);
  });

  testWidgets(
    'a failed slice with zero matches anywhere still shows its error row',
    (tester) async {
      // One slice fails; the other completes with zero matches. The panel
      // must surface the failed directory instead of a bare "no results".
      final failingRoot = '${fixture.path}/missing';
      final slices = [
        ContentSearchSlice(
          fs: LocalFilesystem(),
          root: failingRoot,
          label: 'missing',
        ),
        ContentSearchSlice(
          fs: LocalFilesystem(),
          root: fixture.path,
          label: 'tp_panel_',
        ),
      ];
      final cubit = ContentSearchCubit(
        slices: slices,
        runnerFactory: (s) => s.root == failingRoot
            ? _StubRunner(error: StateError('boom'))
            : _StubRunner(),
        replacerFactory: (_) => throw UnimplementedError(),
      );
      addTearDown(cubit.close);
      await tester.pumpWidget(
        wrap(
          cubit,
          panel: WorkspaceSearchPanel(
            workspaceId: 'ws1',
            slices: slices,
            focusRequest: ValueNotifier<int>(0),
          ),
        ),
      );
      await runSearch(tester, 'hello', cubit: cubit);
      final l10n = tester.element(find.byType(Scaffold)).l10n;
      expect(
        find.text(l10n.workspace.searchSliceError(directory: 'missing')),
        findsOneWidget,
      );
      expect(find.text(l10n.workspace.searchNoResults), findsNothing);
    },
  );

  testWidgets(
    'overlapping roots list the same file twice with independent collapse',
    (tester) async {
      // Nested slices (/ws and /ws/a) match the same absolute file in both —
      // two groups with identical paths but different roots. They must render
      // as distinct tiles (previously a duplicate-ValueKey crash) and collapse
      // independently.
      final dirA = Directory('${fixture.path}/a')..createSync();
      File('${dirA.path}/one.dart').writeAsStringSync('needle alpha\n');

      final slices = [
        ContentSearchSlice(
          fs: LocalFilesystem(),
          root: fixture.path,
          label: 'root',
        ),
        ContentSearchSlice(fs: LocalFilesystem(), root: dirA.path, label: 'a'),
      ];
      final cubit = ContentSearchCubit(
        slices: slices,
        runnerFactory: (s) => ContentSearchRunner(fs: s.fs, root: s.root),
        replacerFactory: (s) => ContentReplacer(fs: s.fs),
      );
      addTearDown(cubit.close);
      await tester.pumpWidget(
        wrap(
          cubit,
          panel: WorkspaceSearchPanel(
            workspaceId: 'ws1',
            slices: slices,
            focusRequest: ValueNotifier<int>(0),
          ),
        ),
      );
      await runSearch(tester, 'needle', cubit: cubit);
      expect(find.text('root'), findsOneWidget);
      expect(find.text('a'), findsOneWidget);
      expect(find.text('a/one.dart'), findsOneWidget);
      expect(find.text('one.dart'), findsOneWidget);
      expect(find.textContaining('needle alpha'), findsNWidgets(2));

      // Collapsing the outer-root group leaves the nested one expanded.
      await tester.tap(find.text('a/one.dart'));
      await tester.pumpAndSettle();
      expect(find.textContaining('needle alpha'), findsOneWidget);
      await tester.tap(find.text('a/one.dart'));
      await tester.pumpAndSettle();
      expect(find.textContaining('needle alpha'), findsNWidgets(2));
    },
  );

  testWidgets('clicking a result row opens the editor with a line selection', (
    tester,
  ) async {
    String? openedPath;
    int? openedLine;
    final cubit = buildCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(
      wrap(
        cubit,
        panel: WorkspaceSearchPanel(
          workspaceId: 'ws1',
          slices: buildSlices(),
          focusRequest: ValueNotifier<int>(0),
          onOpenResult: (path, line) {
            openedPath = path;
            openedLine = line;
          },
        ),
      ),
    );
    await runSearch(tester, 'hello', cubit: cubit);
    await tester.tap(find.textContaining('hello world').first);
    await tester.pumpAndSettle();
    expect(openedPath, endsWith('a.dart'));
    expect(openedLine, 1);
  });

  testWidgets('result rows are click-cursored hover surfaces', (tester) async {
    final cubit = buildCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(wrap(cubit));
    await runSearch(tester, 'hello', cubit: cubit);

    // Each matching line must advertise its tap affordance: TpHover supplies
    // the hover fill and a hand cursor, so the row no longer reads as static
    // text.
    final rowHover = find.ancestor(
      of: find.textContaining('hello world').first,
      matching: find.byType(TpHover),
    );
    expect(rowHover, findsOneWidget);
    final cursor = tester
        .widget<MouseRegion>(
          find
              .descendant(of: rowHover, matching: find.byType(MouseRegion))
              .first,
        )
        .cursor;
    expect(cursor, SystemMouseCursors.click);
  });

  testWidgets(
    'default result open hosts a workbench tab and selects the clicked line',
    (tester) async {
      // The panel must route through WorkbenchEditorOpener: calling
      // EditorCubit.openFile alone loads the file into its bucket but never
      // creates a workbench tab, so WorkbenchBody (which renders only the
      // active tab) shows nothing. Plain .txt keeps the open off the grammar
      // path so no native worker is needed in the test host.
      File(
        '${fixture.path}/note.txt',
      ).writeAsStringSync('first\nneedle here\n');
      // The Rust search engine normalises every separator to '/' on all
      // platforms (`path.to_string_lossy().replace('\\', "/")`), so the tab id
      // the opener receives drops the Windows root's backslashes too.
      final path = p.join(fixture.path, 'note.txt').replaceAll(r'\', '/');

      final editor = EditorCubit(
        fs: LocalFilesystem(),
        storage: fakeHomeStorage(),
      );
      final workbench = WorkbenchCubit();
      final floating = FloatingWorkspaceCubit();
      addTearDown(editor.close);
      addTearDown(workbench.close);
      addTearDown(floating.close);
      final opener = WorkbenchEditorOpener(
        editor: editor,
        workbench: workbench,
        floating: floating,
        markdownViewModes: MarkdownViewModeStore(),
        readMarkdownOpenMode: () => MarkdownOpenMode.preview,
      );
      final cubit = buildCubit();
      addTearDown(cubit.close);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: appLocalizationsSupportedLocales,
          home: MultiRepositoryProvider(
            providers: [
              RepositoryProvider<WorkbenchEditorOpener>.value(value: opener),
            ],
            child: MultiBlocProvider(
              providers: [
                BlocProvider.value(value: editor),
                BlocProvider.value(value: workbench),
                BlocProvider.value(value: floating),
                BlocProvider.value(value: cubit),
              ],
              child: Scaffold(
                body: WorkspaceSearchPanel(
                  workspaceId: 'ws1',
                  slices: buildSlices(),
                  focusRequest: ValueNotifier<int>(0),
                ),
              ),
            ),
          ),
        ),
      );

      await runSearch(tester, 'needle', cubit: cubit);
      await tester.tap(find.textContaining('needle here').first);
      // The open runs real disk + session IO; interleave real event-loop turns.
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      await tester.pumpAndSettle();

      // A file tab must exist somewhere (floating preview by default) for the
      // editor surface to render the file at all.
      expect(
        workbench
            .mergedFloatingStrip('ws1')
            .order
            .any((t) => t.kind == WorkbenchTabKind.file && t.id == path),
        isTrue,
      );
      // The clicked line (2, 1-based) must be selected after the file loads.
      final selection = editor.controllerFor('ws1', path)?.selection;
      expect(selection, isNotNull);
      expect(selection!.baseIndex, 1);
      expect(selection.extentIndex, 1);
    },
  );

  testWidgets('replace all applies through the confirm dialog', (tester) async {
    final cubit = buildCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(wrap(cubit));
    await runSearch(tester, 'hello', cubit: cubit);
    expect(find.textContaining('hello world'), findsWidgets);

    final l10n = tester.element(find.byType(Scaffold)).l10n;
    await tester.tap(find.byTooltip(l10n.editor.findToggleReplace));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), 'hi');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('search-replace-all')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.workspace.searchReplaceAllTitle), findsOneWidget);
    await tester.tap(find.text(l10n.workspace.searchReplace).last);
    // The replace runs real file IO; interleave frames with real event-loop
    // turns so the fake-async zone can complete the read/write.
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pumpAndSettle();
    expect(
      find.text(l10n.workspace.searchReplacedCount(count: 1)),
      findsOneWidget,
    );
    expect(File('${fixture.path}/a.dart').readAsStringSync(), 'hi world\n');
  });

  testWidgets('results over the 2000 cap set the truncated flag', (
    tester,
  ) async {
    File(
      '${fixture.path}/big.txt',
    ).writeAsStringSync(List.generate(2100, (i) => 'match line $i\n').join());
    final cubit = buildCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(wrap(cubit));
    await runSearch(tester, 'match', cubit: cubit);
    expect(cubit.state.truncated, isTrue);
  });

  testWidgets('empty query clears results and shows the empty hint', (
    tester,
  ) async {
    final cubit = buildCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(wrap(cubit));
    await runSearch(tester, 'hello', cubit: cubit);
    expect(find.textContaining('hello world'), findsWidgets);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(cubit.state.files, isEmpty);
    expect(find.textContaining('hello world'), findsNothing);
    final l10n = tester.element(find.byType(Scaffold)).l10n;
    expect(find.text(l10n.workspace.searchEmptyHint), findsOneWidget);
  });

  testWidgets('search panels debounce independently across workspaces', (
    tester,
  ) async {
    final secondFixture = Directory.systemTemp.createTempSync('tp_panel_');
    addTearDown(() => secondFixture.deleteSync(recursive: true));
    File('${secondFixture.path}/b.dart').writeAsStringSync('beta\n');

    final firstCubit = buildCubit();
    final secondCubit = ContentSearchCubit(
      slices: [
        ContentSearchSlice(
          fs: LocalFilesystem(),
          root: secondFixture.path,
          label: 'tp_panel_',
        ),
      ],
      runnerFactory: (s) => ContentSearchRunner(fs: s.fs, root: s.root),
      replacerFactory: (s) => ContentReplacer(fs: s.fs),
    );
    addTearDown(firstCubit.close);
    addTearDown(secondCubit.close);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: Scaffold(
          body: Row(
            children: [
              Expanded(
                child: BlocProvider.value(
                  value: firstCubit,
                  child: WorkspaceSearchPanel(
                    workspaceId: 'ws1',
                    slices: buildSlices(),
                    focusRequest: ValueNotifier<int>(0),
                  ),
                ),
              ),
              Expanded(
                child: BlocProvider.value(
                  value: secondCubit,
                  child: WorkspaceSearchPanel(
                    workspaceId: 'ws2',
                    slices: [
                      ContentSearchSlice(
                        fs: LocalFilesystem(),
                        root: secondFixture.path,
                        label: 'tp_panel_',
                      ),
                    ],
                    focusRequest: ValueNotifier<int>(0),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final fields = find.byType(TextField);
    // Both debounce timers and both engine streams live in the real zone, so
    // the query has to run under runAsync (see [runSearch]).
    await tester.runAsync(() async {
      await tester.enterText(fields.at(0), 'hello');
      await tester.enterText(fields.at(1), 'beta');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while ((firstCubit.state.searching || secondCubit.state.searching) &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    await tester.pump();

    expect(firstCubit.state.query, 'hello');
    expect(secondCubit.state.query, 'beta');
  });

  testWidgets('summary row shows match and file counts after a search', (
    tester,
  ) async {
    final cubit = buildCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(wrap(cubit));
    await runSearch(tester, 'hello', cubit: cubit);
    final l10n = tester.element(find.byType(Scaffold)).l10n;
    expect(
      find.text(l10n.workspace.searchResultSummary(matches: 1, files: 1)),
      findsOneWidget,
    );
  });

  testWidgets('summary row shows the searching label while the engine runs', (
    tester,
  ) async {
    // The real engine drains within a single pump on this tiny fixture, so
    // drive the cubit states directly to pin the searching -> summary swap.
    final cubit = _StubbedSearchCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(wrap(cubit));
    final l10n = tester.element(find.byType(Scaffold)).l10n;
    await tester.enterText(find.byType(TextField).first, 'hello');
    await tester.pump();
    expect(find.text(l10n.workspace.searchSearching), findsNothing);

    cubit.debugEmitState(
      const ContentSearchState(query: 'hello', searching: true),
    );
    await tester.pump();
    expect(find.text(l10n.workspace.searchSearching), findsOneWidget);

    cubit.debugEmitState(
      ContentSearchState(
        query: 'hello',
        files: [
          ContentSearchFileGroup(
            rootKey: fixture.path,
            rootLabel: 'tp_panel_',
            path: '${fixture.path}/a.dart',
            relativePath: 'a.dart',
            lines: [
              ContentSearchLineMatch(
                lineNumber: 1,
                lineText: 'hello world',
                matchStart: 0,
                matchEnd: 5,
              ),
            ],
          ),
        ],
      ),
    );
    await tester.pump();
    expect(find.text(l10n.workspace.searchSearching), findsNothing);
    expect(
      find.text(l10n.workspace.searchResultSummary(matches: 1, files: 1)),
      findsOneWidget,
    );

    // Clearing the query re-arms the debounce so flushing it below runs the
    // safe empty branch instead of the stubbed engine.
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('tapping a file group header collapses and expands its lines', (
    tester,
  ) async {
    final cubit = buildCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(wrap(cubit));
    await runSearch(tester, 'hello', cubit: cubit);
    expect(find.textContaining('hello world'), findsWidgets);
    await tester.tap(find.textContaining('a.dart').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('hello world'), findsNothing);
    await tester.tap(find.textContaining('a.dart').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('hello world'), findsWidgets);
  });

  testWidgets('hover replace button replaces one file after confirm', (
    tester,
  ) async {
    final cubit = buildCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(wrap(cubit));
    final l10n = tester.element(find.byType(Scaffold)).l10n;
    await runSearch(tester, 'hello', cubit: cubit);
    await tester.tap(find.byTooltip(l10n.editor.findToggleReplace));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), 'hi');
    await tester.pump();

    // Without a prior hover the per-file action must stay inert: tapping it
    // must not open the confirm dialog.
    await tester.tap(find.byKey(const ValueKey('search-file-replace-all')));
    await tester.pump();
    expect(find.text(l10n.workspace.searchReplaceAllTitle), findsNothing);

    // Synthesize mouse hover over the button to activate it.
    final hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await hover.addPointer(
      location: tester.getCenter(
        find.byKey(const ValueKey('search-file-replace-all')),
      ),
    );
    addTearDown(hover.removePointer);
    await tester.pumpAndSettle();

    // The finder resolves through Tooltip's overlay surrogate, which never
    // participates in hit testing; the inner action receives the tap.
    await tester.tap(
      find.byKey(const ValueKey('search-file-replace-all')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.workspace.searchReplaceAllTitle), findsOneWidget);
    await tester.tap(find.text(l10n.workspace.searchReplace).last);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pumpAndSettle();
    expect(File('${fixture.path}/a.dart').readAsStringSync(), 'hi world\n');
  });

  testWidgets('chevron toggles the replace row', (tester) async {
    final cubit = buildCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(wrap(cubit));
    final l10n = tester.element(find.byType(Scaffold)).l10n;
    expect(find.byKey(const ValueKey('search-replace-all')), findsNothing);
    await tester.tap(find.byTooltip(l10n.editor.findToggleReplace));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-replace-all')), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.editor.findToggleReplace));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-replace-all')), findsNothing);
  });

  testWidgets('details toggle reveals include/exclude and gitignore', (
    tester,
  ) async {
    final cubit = buildCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(wrap(cubit));
    final l10n = tester.element(find.byType(Scaffold)).l10n;
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text(l10n.workspace.searchFilesToInclude), findsNothing);
    await tester.tap(find.byTooltip(l10n.workspace.searchToggleDetails));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(3));
    expect(find.text(l10n.workspace.searchFilesToInclude), findsOneWidget);
    expect(find.text(l10n.workspace.searchFilesToExclude), findsOneWidget);
    expect(find.text(l10n.workspace.searchUseGitignore), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.workspace.searchToggleDetails));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('option toggles flow into the searched options', (tester) async {
    final cubit = buildCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(wrap(cubit));
    final l10n = tester.element(find.byType(Scaffold)).l10n;
    await tester.tap(find.byTooltip(l10n.workspace.searchToggleDetails));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.editor.findMatchCase));
    await tester.tap(find.byTooltip(l10n.editor.findUseRegex));
    await tester.pump();
    await runSearch(tester, 'hello', cubit: cubit);
    expect(cubit.state.useGitignore, isFalse);
    expect(cubit.state.caseSensitive, isTrue);
    expect(cubit.state.isRegex, isFalse);
  });

  testWidgets('search fields render as standalone pills', (tester) async {
    final cubit = buildCubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(wrap(cubit));

    final fields = tester
        .widgetList<FindField>(find.byType(FindField))
        .toList();
    expect(fields, isNotEmpty);
    expect(fields.every((field) => field.standalone), isTrue);
  });
}
