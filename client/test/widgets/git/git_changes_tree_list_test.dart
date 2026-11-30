import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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
    String? selectedPath,
    ValueChanged<String>? onSelect,
    bool treeIndentGuidesVisible = true,
  }) => MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    home: BlocProvider.value(
      value: cubit, // folder tiles read expanded state via context
      child: Scaffold(
        body: GitChangesTreeList(
          changesTreeView: cubit.state.changesTreeView,
          unversionedTreeView: cubit.state.unversionedTreeView,
          cubit: cubit,
          listScrollController: ScrollController(),
          horizontalScrollController: ScrollController(),
          selectedPath: selectedPath,
          onSelect: onSelect ?? (_) {},
          onOpenDiff: (_) {},
          onConfirmDiscard: (_) {},
          onOpenFile: (_) {},
          treeIndentGuidesVisible: treeIndentGuidesVisible,
        ),
      ),
    ),
  );

  testWidgets('nested git change rows honor the indent guides preference', (
    tester,
  ) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _NestedTreeStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    expect(cubit.state.changesTreeView.rows.any((row) => row.depth == 2), isTrue);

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
              changesTreeView: treeView,
              unversionedTreeView: cubit.state.unversionedTreeView,
              cubit: cubit,
              listScrollController: ScrollController(),
              horizontalScrollController: ScrollController(),
              selectedPath: null,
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

  testWidgets('single click on a row calls onSelect with the change path', (
    tester,
  ) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _TreeStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    final selected = <String>[];
    await runOnDesktop(tester, () async {
      await tester.pumpWidget(
        buildTreeList(cubit: cubit, onSelect: (path) => selected.add(path)),
      );
      await tester.pump();

      await tester.tap(find.text('a.java'));
      // Both onTap and onDoubleTap registered → tap fires after the
      // double-tap window expires.
      await tester.pump(const Duration(milliseconds: 400));
      expect(selected, ['a.java']);
    });
  });

  testWidgets('selectedPath highlights the matching file row', (tester) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _TreeStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    await tester.pumpWidget(
      buildTreeList(cubit: cubit, selectedPath: 'a.java'),
    );
    await tester.pump();

    GitChangeTile tileOf(String name) => tester.widget<GitChangeTile>(
      find.ancestor(of: find.text(name), matching: find.byType(GitChangeTile)),
    );
    expect(tileOf('a.java').selected, isTrue);
    expect(tileOf('b.dart').selected, isFalse);
  });

  testWidgets(
    'root select-all is checked when all selected; tapping it clears the selection',
    (tester) async {
      final cubit = GitCubit(
        registry: AgentCatalog.instance,
        service: _TreeStub(),
      );
      addTearDown(cubit.close);
      await cubit.setRepoRoot(
        '/repo',
      ); // a.java + b.dart auto-selected; new.cpp not
      await tester.pumpWidget(buildTreeList(cubit: cubit));
      await tester.pump();

      final changesToggle = find.byKey(
        const ValueKey('git-section-toggle-changes'),
      );
      expect(tester.widget<Checkbox>(changesToggle).value, isTrue);

      await tester.tap(changesToggle);
      await tester.pump();
      // selectNone(changes) is a pure selection op now, so the tracked
      // selection clears; new.cpp was never selected.
      expect(cubit.state.selectedPaths, isEmpty);
    },
  );

  testWidgets('unversioned section select-all adds unversioned files', (
    tester,
  ) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _TreeStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo'); // new.cpp unchecked by default
    await tester.pumpWidget(buildTreeList(cubit: cubit));
    await tester.pump();

    final unversionedToggle = find.byKey(
      const ValueKey('git-section-toggle-unversioned'),
    );
    expect(tester.widget<Checkbox>(unversionedToggle).value, isFalse);

    await tester.tap(unversionedToggle);
    await tester.pump();
    // selectAll(section) is additive: tracked a.java + b.dart stay selected,
    // only the unversioned file is newly added.
    expect(cubit.state.selectedPaths, {'a.java', 'b.dart', 'new.cpp'});
  });
}
