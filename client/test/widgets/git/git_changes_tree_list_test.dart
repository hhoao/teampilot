import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/git_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/git_status.dart';
import 'package:teampilot/services/git/git_service.dart';
import 'package:teampilot/widgets/git/git_change_tile.dart';
import 'package:teampilot/widgets/git/git_changes_tree_list.dart';
import 'package:teampilot/widgets/tree_indent_guides.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

class _TreeStub extends GitService {
  @override
  Future<bool> get isAvailable async => true;

  @override
  Future<GitRepoStatus> status(String dir) async => GitRepoStatus(
    isRepository: true,
    branch: 'main',
    staged: const [
      GitFileChange(path: 'a.java', kind: GitChangeKind.added, staged: true),
    ],
    unstaged: const [
      GitFileChange(
        path: 'b.dart',
        kind: GitChangeKind.modified,
        staged: false,
      ),
      GitFileChange(
        path: 'new.cpp',
        kind: GitChangeKind.untracked,
        staged: false,
      ),
    ],
  );

  @override
  Future<List<String>> branches(String dir) async => const ['main'];
}

class _NestedTreeStub extends GitService {
  @override
  Future<bool> get isAvailable async => true;

  @override
  Future<GitRepoStatus> status(String dir) async => GitRepoStatus(
    isRepository: true,
    branch: 'main',
    staged: const [],
    unstaged: const [
      GitFileChange(
        path: 'lib/src/deep.dart',
        kind: GitChangeKind.modified,
        staged: false,
      ),
      GitFileChange(
        path: 'lib/src/last.dart',
        kind: GitChangeKind.modified,
        staged: false,
      ),
      GitFileChange(
        path: 'lib/other.dart',
        kind: GitChangeKind.modified,
        staged: false,
      ),
    ],
  );

  @override
  Future<List<String>> branches(String dir) async => const ['main'];
}

class _LongNameStub extends GitService {
  @override
  Future<bool> get isAvailable async => true;

  @override
  Future<GitRepoStatus> status(String dir) async => const GitRepoStatus(
    isRepository: true,
    branch: 'main',
    staged: [],
    unstaged: [
      GitFileChange(
        path:
            'workbench_layout_snapshot_repository_with_a_very_long_filename.dart',
        kind: GitChangeKind.modified,
        staged: false,
      ),
      GitFileChange(
        path:
            'workspace_project_config_repository_with_another_long_filename.dart',
        kind: GitChangeKind.modified,
        staged: false,
      ),
    ],
  );

  @override
  Future<List<String>> branches(String dir) async => const ['main'];
}

class _NestedLongNameStub extends GitService {
  @override
  Future<bool> get isAvailable async => true;

  @override
  Future<GitRepoStatus> status(String dir) async => const GitRepoStatus(
    isRepository: true,
    branch: 'main',
    staged: [],
    unstaged: [
      GitFileChange(
        path:
            'lib/src/deep_file_with_a_very_long_name_for_horizontal_scrolling.dart',
        kind: GitChangeKind.modified,
        staged: false,
      ),
    ],
  );

  @override
  Future<List<String>> branches(String dir) async => const ['main'];
}

class _UntrackedOnlyStub extends GitService {
  @override
  Future<bool> get isAvailable async => true;

  @override
  Future<GitRepoStatus> status(String dir) async => GitRepoStatus(
    isRepository: true,
    branch: 'main',
    staged: const [],
    unstaged: const [
      GitFileChange(
        path: 'brand_new.dart',
        kind: GitChangeKind.untracked,
        staged: false,
      ),
    ],
  );

  @override
  Future<List<String>> branches(String dir) async => const ['main'];
}

void main() {
  Future<void> runOnDesktop(
    WidgetTester tester,
    Future<void> Function() body,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  Widget buildTreeList({
    required GitCubit cubit,
    GitChangeSelection? selected,
    ValueChanged<GitChangeSelection>? onSelect,
    bool treeIndentGuidesVisible = true,
    bool horizontalScrollEnabled = true,
    double? width,
    ValueChanged<ScrollNotification>? onScrollNotification,
  }) {
    final list = GitChangesTreeList(
      stagedTreeView: cubit.state.stagedTreeView,
      changesTreeView: cubit.state.changesTreeView,
      unversionedTreeView: cubit.state.unversionedTreeView,
      cubit: cubit,
      listScrollController: ScrollController(),
      selected: selected,
      onSelect: onSelect ?? (_) {},
      onOpenDiff: (_) {},
      onConfirmDiscard: (_) {},
      onOpenFile: (_) {},
      treeIndentGuidesVisible: treeIndentGuidesVisible,
      horizontalScrollEnabled: horizontalScrollEnabled,
    );
    final observedList = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        onScrollNotification?.call(notification);
        return false;
      },
      child: list,
    );
    return MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appLocalizationsSupportedLocales,
      home: BlocProvider.value(
        value: cubit, // folder tiles read expanded state via context
        child: Scaffold(
          body: width == null
              ? observedList
              : Center(
                  child: SizedBox(width: width, child: observedList),
                ),
        ),
      ),
    );
  }

  testWidgets('horizontal scrolling stays synchronized and pins status', (
    tester,
  ) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _LongNameStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    await tester.pumpWidget(buildTreeList(cubit: cubit, width: 280));
    await tester.pump();

    final paths = cubit.state.changesTreeView.rows
        .where((row) => !row.isFolder)
        .map((row) => row.change!.path)
        .toList();
    final tiles = [
      for (final path in paths) find.byKey(ValueKey('changes:file:$path')),
    ];
    final scrollables = [
      for (final tile in tiles)
        find.descendant(of: tile, matching: find.byType(SingleChildScrollView)),
    ];
    final statuses = [
      for (final tile in tiles)
        find.descendant(of: tile, matching: find.text('M')),
    ];
    expect(scrollables, hasLength(2));
    final statusOffsetsBefore = [
      for (final status in statuses) tester.getCenter(status).dx,
    ];
    final labelOffsetBefore = tester
        .getCenter(find.text(paths.first.split('/').last))
        .dx;
    final checkbox = find.descendant(
      of: tiles.first,
      matching: find.byType(Checkbox),
    );
    final checkboxOffsetBefore = tester.getCenter(checkbox).dx;
    final tileWidgetBefore = tester.widget<GitChangeTile>(tiles.first);
    final checkboxWidgetBefore = tester.widget<Checkbox>(checkbox);

    final controller = tester
        .widget<SingleChildScrollView>(scrollables.first)
        .controller!;
    controller.jumpTo(80);
    await tester.pump();

    expect(controller.offset, 80);
    for (final scrollable in scrollables) {
      final rowController = tester
          .widget<SingleChildScrollView>(scrollable)
          .controller!;
      expect(rowController.offset, 80);
    }
    for (var index = 0; index < statuses.length; index++) {
      expect(tester.getCenter(statuses[index]).dx, statusOffsetsBefore[index]);
    }
    expect(
      tester.getCenter(find.text(paths.first.split('/').last)).dx,
      lessThan(labelOffsetBefore),
    );
    expect(tester.getCenter(checkbox).dx, lessThan(checkboxOffsetBefore));
    expect(tester.widget<GitChangeTile>(tiles.first), same(tileWidgetBefore));
    expect(tester.widget<Checkbox>(checkbox), same(checkboxWidgetBefore));
    expect(tester.takeException(), isNull);
  });

  testWidgets('synchronized rows emit only source scroll notifications', (
    tester,
  ) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _LongNameStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    var starts = 0;
    var updates = 0;
    var ends = 0;
    await tester.pumpWidget(
      buildTreeList(
        cubit: cubit,
        width: 280,
        onScrollNotification: (notification) {
          if (notification.metrics.axis != Axis.horizontal) return;
          if (notification is ScrollStartNotification) starts++;
          if (notification is ScrollUpdateNotification) updates++;
          if (notification is ScrollEndNotification) ends++;
        },
      ),
    );
    await tester.pump();

    final path = cubit.state.changesTreeView.rows
        .where((row) => !row.isFolder)
        .first
        .change!
        .path;
    final tile = find.byKey(ValueKey('changes:file:$path'));
    final scrollable = find.descendant(
      of: tile,
      matching: find.byType(SingleChildScrollView),
    );
    tester.widget<SingleChildScrollView>(scrollable).controller!.jumpTo(80);
    await tester.pump();

    expect(starts, 1);
    expect(updates, 1);
    expect(ends, 1);
  });

  testWidgets('dragging a row repaints guides without rebuilding widgets', (
    tester,
  ) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _NestedLongNameStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    await tester.pumpWidget(buildTreeList(cubit: cubit, width: 280));
    await tester.pump();

    final path = cubit.state.changesTreeView.rows
        .where((row) => !row.isFolder)
        .first
        .change!
        .path;
    final tile = find.byKey(ValueKey('changes:file:$path'));
    final guides = find.ancestor(
      of: tile,
      matching: find.byType(TreeIndentGuides),
    );
    final tileWidget = tester.widget<GitChangeTile>(tile);
    final guidesWidget = tester.widget<TreeIndentGuides>(guides);
    final checkbox = find.descendant(of: tile, matching: find.byType(Checkbox));
    final checkboxWidget = tester.widget<Checkbox>(checkbox);

    await tester.drag(tile, const Offset(-80, 0));
    await tester.pumpAndSettle();

    expect(tester.widget<GitChangeTile>(tile), same(tileWidget));
    expect(tester.widget<TreeIndentGuides>(guides), same(guidesWidget));
    expect(tester.widget<Checkbox>(checkbox), same(checkboxWidget));
    expect(tester.takeException(), isNull);
  });

  testWidgets('indent guides follow whole-row horizontal scrolling', (
    tester,
  ) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _NestedLongNameStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    await tester.pumpWidget(buildTreeList(cubit: cubit, width: 280));
    await tester.pump();

    final path = cubit.state.changesTreeView.rows
        .where((row) => !row.isFolder)
        .first
        .change!
        .path;
    final tile = find.byKey(ValueKey('changes:file:$path'));
    final guides = find.ancestor(
      of: tile,
      matching: find.byType(TreeIndentGuides),
    );
    final scrollable = find.descendant(
      of: tile,
      matching: find.byType(SingleChildScrollView),
    );
    final controller = tester
        .widget<SingleChildScrollView>(scrollable)
        .controller!;
    final guidesWidget = tester.widget<TreeIndentGuides>(guides);
    expect(guidesWidget.repaint, same(controller));
    expect(guidesWidget.offsetBuilder!(), 0);
    expect(
      find.ancestor(
        of: tile,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is AnimatedBuilder && widget.listenable == controller,
        ),
      ),
      findsNothing,
    );
    controller.jumpTo(80);
    await tester.pump();

    expect(guidesWidget.offsetBuilder!(), 80);
    expect(tester.widget<TreeIndentGuides>(guides), same(guidesWidget));
    expect(tester.takeException(), isNull);
  });

  testWidgets('fitting rows avoid horizontal scroll views when enabled', (
    tester,
  ) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _TreeStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    await tester.pumpWidget(buildTreeList(cubit: cubit, width: 280));
    await tester.pump();

    for (final row in cubit.state.changesTreeView.rows) {
      if (row.isFolder) continue;
      final tile = find.byKey(ValueKey('changes:file:${row.change!.path}'));
      expect(
        find.descendant(of: tile, matching: find.byType(SingleChildScrollView)),
        findsNothing,
      );
    }
  });

  testWidgets(
    'disabled horizontal scrolling keeps status visible and ellipsizes',
    (tester) async {
      final cubit = GitCubit(
        registry: AgentCatalog.instance,
        service: _LongNameStub(),
      );
      addTearDown(cubit.close);
      await cubit.setRepoRoot('/repo');
      await tester.pumpWidget(
        buildTreeList(cubit: cubit, width: 280, horizontalScrollEnabled: false),
      );
      await tester.pump();

      for (final row in cubit.state.changesTreeView.rows) {
        if (row.isFolder) continue;
        final tile = find.byKey(ValueKey('changes:file:${row.change!.path}'));
        expect(
          find.descendant(
            of: tile,
            matching: find.byType(SingleChildScrollView),
          ),
          findsNothing,
        );
        final label = tester.widget<Text>(
          find.descendant(of: tile, matching: find.text(row.change!.path)),
        );
        expect(label.overflow, TextOverflow.ellipsis);
        final status = find.descendant(of: tile, matching: find.text('M'));
        expect(
          tester.getRect(status).right,
          lessThanOrEqualTo(tester.getRect(tile).right),
        );
        expect(tester.getCenter(status).dx, greaterThan(200));
      }
    },
  );

  testWidgets('toggling horizontal scrolling detaches rows cleanly', (
    tester,
  ) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _LongNameStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    await tester.pumpWidget(buildTreeList(cubit: cubit, width: 280));
    await tester.pump();

    final path = cubit.state.changesTreeView.rows
        .where((row) => !row.isFolder)
        .first
        .change!
        .path;
    final tile = find.byKey(ValueKey('changes:file:$path'));
    final scrollable = find.descendant(
      of: tile,
      matching: find.byType(SingleChildScrollView),
    );
    final controller = tester
        .widget<SingleChildScrollView>(scrollable)
        .controller!;
    controller.jumpTo(80);
    await tester.pump();

    await tester.pumpWidget(
      buildTreeList(cubit: cubit, width: 280, horizontalScrollEnabled: false),
    );
    await tester.pump();
    expect(
      find.descendant(of: tile, matching: find.byType(SingleChildScrollView)),
      findsNothing,
    );

    await tester.pumpWidget(buildTreeList(cubit: cubit, width: 280));
    await tester.pump();
    final resetController = tester
        .widget<SingleChildScrollView>(scrollable)
        .controller!;
    expect(resetController.offset, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('nested git change rows honor the indent guides preference', (
    tester,
  ) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _NestedTreeStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    expect(
      cubit.state.changesTreeView.rows.any((row) => row.depth == 2),
      isTrue,
    );

    Finder guideFor(String name) => find.ancestor(
      of: find.text(name),
      matching: find.byType(TreeIndentGuides),
    );
    await tester.pumpWidget(buildTreeList(cubit: cubit));
    await tester.pump();
    expect(guideFor('deep.dart'), findsOneWidget);
    expect(guideFor('last.dart'), findsOneWidget);

    await tester.pumpWidget(
      buildTreeList(cubit: cubit, treeIndentGuidesVisible: false),
    );
    await tester.pump();
    expect(guideFor('deep.dart'), findsNothing);
    expect(guideFor('last.dart'), findsNothing);
  });

  testWidgets('renders Changes root header with count and rows', (
    tester,
  ) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _TreeStub(),
    );
    addTearDown(cubit.close);
    // Fully await the initial status load (a fire-and-forget cascade +
    // `refresh()` coalescing would capture an empty treeView).
    await cubit.setRepoRoot('/repo');
    final treeView = cubit.state.changesTreeView;

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: BlocProvider.value(
          value: cubit, // folder tiles read expanded state via context
          child: Scaffold(
            body: GitChangesTreeList(
              stagedTreeView: cubit.state.stagedTreeView,
              changesTreeView: treeView,
              unversionedTreeView: cubit.state.unversionedTreeView,
              cubit: cubit,
              listScrollController: ScrollController(),
              selected: null,
              onSelect: (_) {},
              onOpenDiff: (_) {},
              onConfirmDiscard: (_) {},
              onOpenFile: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Changes'), findsOneWidget);
    expect(find.byType(Checkbox), findsWidgets); // root select-all + file row
    // both file rows rendered
    expect(find.text('a.java'), findsOneWidget);
    expect(find.text('b.dart'), findsOneWidget);
    expect(find.text('Unversioned Files'), findsOneWidget);
    expect(find.text('new.cpp'), findsOneWidget);
  });

  testWidgets('only-untracked repo hides the empty Changes section header', (
    tester,
  ) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _UntrackedOnlyStub(),
    );
    addTearDown(cubit.close);
    // Fresh clone / new project: the only status entry is an untracked file.
    await cubit.setRepoRoot('/repo');
    expect(cubit.state.changesTreeView.totalCount, 0);
    expect(cubit.state.unversionedTreeView.totalCount, 1);

    await tester.pumpWidget(buildTreeList(cubit: cubit));
    await tester.pump();

    expect(find.text('Changes'), findsNothing);
    expect(find.text('Unversioned Files'), findsOneWidget);
    expect(find.text('brand_new.dart'), findsOneWidget);
  });

  testWidgets('single click on a row calls onSelect with the change', (
    tester,
  ) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _TreeStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    final selected = <GitChangeSelection>[];
    await runOnDesktop(tester, () async {
      await tester.pumpWidget(
        buildTreeList(
          cubit: cubit,
          onSelect: (selection) => selected.add(selection),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('a.java'));
      // Both onTap and onDoubleTap registered → tap fires after the
      // double-tap window expires.
      await tester.pump(const Duration(milliseconds: 400));
      expect(selected, hasLength(1));
      expect(selected.single.change.path, 'a.java');
      expect(selected.single.section, GitChangesSection.staged);
    });
  });

  testWidgets('selected highlights the matching file row', (tester) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _TreeStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    await tester.pumpWidget(
      buildTreeList(
        cubit: cubit,
        selected: (
          change: const GitFileChange(
            path: 'a.java',
            kind: GitChangeKind.added,
            staged: true,
          ),
          section: GitChangesSection.staged,
        ),
      ),
    );
    await tester.pump();

    GitChangeTile tileOf(String name) => tester.widget<GitChangeTile>(
      find.ancestor(of: find.text(name), matching: find.byType(GitChangeTile)),
    );
    expect(tileOf('a.java').selected, isTrue);
    expect(tileOf('b.dart').selected, isFalse);
  });

  testWidgets('renders staged, changes and unversioned sections', (
    tester,
  ) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _TreeStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    await tester.pumpWidget(buildTreeList(cubit: cubit));
    await tester.pump();

    expect(find.byKey(const ValueKey('staged:file:a.java')), findsOneWidget);
    expect(find.byKey(const ValueKey('changes:file:b.dart')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('unversioned:file:new.cpp')),
      findsOneWidget,
    );
    expect(find.text('a.java'), findsOneWidget);
    expect(find.text('b.dart'), findsOneWidget);
    expect(find.text('new.cpp'), findsOneWidget);
  });

  testWidgets('staged rows render a checked index checkbox', (tester) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _TreeStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    await tester.pumpWidget(buildTreeList(cubit: cubit));
    await tester.pump();

    final checkbox = find.descendant(
      of: find.byKey(const ValueKey('staged:file:a.java')),
      matching: find.byType(Checkbox),
    );
    expect(tester.widget<Checkbox>(checkbox).value, isTrue);

    final changesBox = find.descendant(
      of: find.byKey(const ValueKey('changes:file:b.dart')),
      matching: find.byType(Checkbox),
    );
    expect(tester.widget<Checkbox>(changesBox).value, isFalse);
  });
}
