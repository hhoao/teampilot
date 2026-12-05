import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:teampilot/cubits/editor_cubit.dart' show DiffReload;
import 'package:teampilot/cubits/git_graph_cubit.dart';
import 'package:teampilot/cubits/layout_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/diff_identity.dart';
import 'package:teampilot/models/git_compare.dart';
import 'package:teampilot/models/git_graph.dart';
import 'package:teampilot/models/layout_preferences.dart';
import 'package:teampilot/pages/git_graph/git_graph_detail_pane.dart';
import 'package:teampilot/services/workbench/workbench_editor_opener.dart';
import 'package:teampilot/widgets/diff/diff_viewer.dart';

import '../../support/git_graph_test_fakes.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

GitCommitDetail detail() => GitCommitDetail(
  hash: 'c1',
  parents: const ['p0'],
  authorName: 'Ann',
  authorEmail: 'ann@x',
  authorDate: DateTime.utc(2026, 8, 25),
  subject: 'subj',
  body: 'body',
  files: const [GitCommitFileChange('a.dart', GitCommitFileStatus.modified)],
);

GitCommitDetail nestedDetail() => GitCommitDetail(
  hash: 'c1',
  parents: const ['p0'],
  authorName: 'Ann',
  authorEmail: 'ann@x',
  authorDate: DateTime.utc(2026, 8, 25),
  subject: 'subj',
  body: 'body',
  files: const [
    GitCommitFileChange('lib/a.dart', GitCommitFileStatus.modified),
    GitCommitFileChange('lib/b.dart', GitCommitFileStatus.added),
  ],
);

/// 固定「提交文件打开位置」偏好的替身：直接改内存 state，不落盘。
class _FixedModeLayoutCubit extends LayoutCubit {
  _FixedModeLayoutCubit(GitCommitFileOpenMode mode) {
    emit(
      state.copyWith(
        preferences: state.preferences.copyWith(gitCommitFileOpenMode: mode),
      ),
    );
  }
}

/// 记录 openDiff 调用的 [WorkbenchEditorOpener] 替身。
class _RecordingOpener implements WorkbenchEditorOpener {
  final List<(DiffIdentity, String, bool)> diffs = [];
  DiffReload? reload;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  void openDiff({
    required String workspaceId,
    required DiffIdentity identity,
    required String title,
    required String diffText,
    DiffReload? reloadDiff,
    Future<void> Function()? onWorkingTreeWritten,
    bool preview = true,
    bool asNewTab = false,
  }) {
    diffs.add((identity, title, asNewTab));
    reload = reloadDiff;
  }
}

Widget host(
  GitGraphCubit cubit, {
  LayoutCubit? layout,
  WorkbenchEditorOpener? opener,
}) => MaterialApp(
  localizationsDelegates: appLocalizationsDelegates,
  supportedLocales: appLocalizationsSupportedLocales,
  home: MultiProvider(
    providers: [
      BlocProvider.value(value: cubit),
      BlocProvider.value(value: layout ?? LayoutCubit()),
      if (opener != null) Provider<WorkbenchEditorOpener>.value(value: opener),
    ],
    child: Scaffold(
      body: GitGraphDetailPane(workspaceId: 'ws', onBack: () {}),
    ),
  ),
);

Future<GitGraphCubit> pumpPane(
  WidgetTester tester,
  GitCommitDetail Function() detail, {
  LayoutCubit? layout,
  WorkbenchEditorOpener? opener,
}) async {
  final history = FakeHistoryForGraph(
    rows: [graphCommitRow('c1')],
    detail: detail(),
  );
  final cubit = GitGraphCubit(
    history: history,
    git: FakeGitForGraph(repoStatus()),
  );
  addTearDown(cubit.close);
  await cubit.setRepoRoot('/repo');
  await cubit.selectCommit('c1');
  await tester.pumpWidget(host(cubit, layout: layout, opener: opener));
  await tester.pumpAndSettle();
  return cubit;
}

void main() {
  testWidgets(
    'inline mode shows metadata and file list; tapping file opens embedded diff',
    (tester) async {
      final layout = _FixedModeLayoutCubit(GitCommitFileOpenMode.inline);
      addTearDown(layout.close);
      final cubit = await pumpPane(tester, detail, layout: layout);
      expect(find.text('subj'), findsWidgets);
      expect(find.text('a.dart'), findsOneWidget);

      await tester.tap(find.text('a.dart'));
      await tester.pumpAndSettle();
      expect(cubit.state.openFilePath, 'a.dart');
      expect(find.byType(DiffViewer), findsOneWidget);
    },
  );

  testWidgets('tree toggle groups files under collapsible folders', (
    tester,
  ) async {
    final layout = _FixedModeLayoutCubit(GitCommitFileOpenMode.inline);
    addTearDown(layout.close);
    await pumpPane(tester, nestedDetail, layout: layout);
    // 默认扁平列表：显示完整路径。
    expect(find.text('lib/a.dart'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('git-graph-commit-files-view-toggle')),
    );
    await tester.pumpAndSettle();
    // 树形式：文件夹 + 文件名。
    expect(find.text('lib'), findsOneWidget);
    expect(find.text('a.dart'), findsOneWidget);
    expect(find.text('b.dart'), findsOneWidget);
    expect(find.text('lib/a.dart'), findsNothing);

    // 折叠文件夹：子文件隐藏。
    await tester.tap(find.text('lib'));
    await tester.pumpAndSettle();
    expect(find.text('a.dart'), findsNothing);
    expect(find.text('lib'), findsOneWidget);

    // 切回列表。
    await tester.tap(
      find.byKey(const ValueKey('git-graph-commit-files-view-toggle')),
    );
    await tester.pumpAndSettle();
    expect(find.text('lib/a.dart'), findsOneWidget);
    expect(find.text('lib'), findsNothing);
  });

  testWidgets(
    'tab mode opens the file diff as a new tab and keeps the file list',
    (tester) async {
      final layout = _FixedModeLayoutCubit(GitCommitFileOpenMode.tab);
      addTearDown(layout.close);
      final opener = _RecordingOpener();
      final cubit = await pumpPane(
        tester,
        detail,
        layout: layout,
        opener: opener,
      );

      await tester.tap(find.text('a.dart'));
      await tester.pumpAndSettle();

      expect(opener.diffs, hasLength(1));
      final (identity, title, asNewTab) = opener.diffs.single;
      expect(identity, isA<CompareDiffIdentity>());
      expect(
        identity,
        CompareDiffIdentity(
          absolutePath: p.join('/repo', 'a.dart'),
          repoRoot: '/repo',
          left: const GitCompareRef('p0'),
          right: const GitCompareRef('c1'),
        ),
      );
      expect(title, 'a.dart');
      expect(asNewTab, isTrue, reason: '每个文件应开成独立标签页');
      // reloader 让 diff 工具栏保留「忽略空白 / 显示全部」。
      expect(opener.reload, isNotNull);
      expect(await opener.reload!(true, true), isNotEmpty);
      // 详情栏不再切到内嵌 diff，始终保持文件列表。
      expect(cubit.state.openFilePath, isNull);
      expect(find.byType(DiffViewer), findsNothing);
      expect(find.text('a.dart'), findsOneWidget);
    },
  );
}
