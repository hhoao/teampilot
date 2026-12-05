import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/ai_feature_settings_cubit.dart';
import 'package:teampilot/cubits/editor_cubit.dart';
import 'package:teampilot/cubits/floating_workspace/floating_workspace_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/git_status.dart';
import 'package:teampilot/models/layout_preferences.dart';
import 'package:teampilot/repositories/app_settings_repository.dart';
import 'package:teampilot/services/editor/markdown_view_mode_store.dart';
import 'package:teampilot/services/git/git_repo_store.dart';
import 'package:teampilot/services/git/git_service.dart';
import 'package:teampilot/services/storage/runtime_context.dart';
import 'package:teampilot/services/workbench/workbench_editor_opener.dart';
import 'package:teampilot/services/workspace/workspace_tools_scope.dart';
import 'package:teampilot/widgets/git/git_source_control_panel.dart';
import 'package:teampilot/widgets/right_tools/right_tools_lifecycle.dart';

import '../../support/post_frame_test_harness.dart';
import '../../support/test_runtime_context.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

/// 多项目工作区：面板把当前展示的 repo root 报给 lifecycle host，
/// 磁盘事件驱动的刷新以它为全速 root（GitRepoStore.refreshAll）。
class _EmptyGitStub extends GitService {
  static final initCalls = <String>[];
  static Completer<void>? initCompleter;

  @override
  Future<bool> get isAvailable async => true;

  @override
  Future<GitRepoStatus> status(String dir) async =>
      const GitRepoStatus(isRepository: false, hasCommits: false);

  @override
  Future<void> init(String dir) async {
    initCalls.add(dir);
    await initCompleter?.future;
  }
}

class _SubmoduleGitStub extends GitService {
  bool submoduleInitialized = false;
  bool pointerChanged = false;
  bool submoduleClean = false;
  final List<String> diffCalls = [];

  final List<String> initSubmoduleCalls = [];

  @override
  Future<void> initSubmodule(String dir, String relativePath) async {
    initSubmoduleCalls.add('$dir:$relativePath');
    submoduleInitialized = true;
  }

  @override
  Future<bool> get isAvailable async => true;

  @override
  Future<GitRepoStatus> status(String dir) async {
    if (dir == '/repo-a') {
      return GitRepoStatus(
        isRepository: true,
        branch: 'main',
        hasCommits: true,
        unstaged: [
          GitFileChange(
            path: 'packages/sub',
            kind: GitChangeKind.modified,
            staged: false,
            isSubmodule: true,
            submoduleCommitChanged: pointerChanged,
            submoduleWorktreeDirty: !pointerChanged,
          ),
        ],
      );
    }
    if (dir == '/repo-a/packages/sub') {
      if (!submoduleInitialized) {
        return const GitRepoStatus(isRepository: false, hasCommits: false);
      }
      if (submoduleClean) {
        return const GitRepoStatus(
          isRepository: true,
          branch: 'main',
          hasCommits: true,
        );
      }
      return const GitRepoStatus(
        isRepository: true,
        branch: 'main',
        hasCommits: true,
        unstaged: [
          GitFileChange(
            path: 'lib/file.dart',
            kind: GitChangeKind.modified,
            staged: false,
          ),
        ],
      );
    }
    return const GitRepoStatus(isRepository: false, hasCommits: false);
  }

  @override
  Future<String> diffAgainstHead(
    String dir,
    String relativePath, {
    bool ignoreWhitespace = false,
    bool fullContext = false,
    bool untracked = false,
  }) async {
    diffCalls.add('$dir:$relativePath');
    return 'diff -- $relativePath\n';
  }
}

void main() {
  late RuntimeContext workContext;
  late GitRepoStore store;
  late ValueNotifier<String?> selectedRoot;
  late GitService Function() serviceFactory;

  setUp(() {
    setUpTestAppStorage();
    _EmptyGitStub.initCalls.clear();
    _EmptyGitStub.initCompleter = null;
    workContext = testRuntimeContext('/home');
    serviceFactory = _EmptyGitStub.new;
    GitService.debugOverrideFactory = () => serviceFactory();
    GitService.debugResetExecutableCache();
    store = GitRepoStore(registry: AgentCatalog.instance);
    selectedRoot = ValueNotifier<String?>(null);
  });

  tearDown(() {
    final initCompleter = _EmptyGitStub.initCompleter;
    if (initCompleter != null && !initCompleter.isCompleted) {
      initCompleter.complete();
    }
    _EmptyGitStub.initCalls.clear();
    _EmptyGitStub.initCompleter = null;
    GitService.debugOverrideFactory = null;
    GitService.debugResetExecutableCache();
    store.dispose();
    tearDownTestAppStorage();
  });

  Widget wrap(Widget child) {
    final aiSettings = AiFeatureSettingsCubit(
      repository: InMemoryAppSettingsRepository(),
    );
    final editor = EditorCubit(storage: testHomeStorage);
    final workbench = WorkbenchCubit();
    final floating = FloatingWorkspaceCubit()..setActiveWorkspace('ws-test');
    addTearDown(aiSettings.close);
    addTearDown(editor.close);
    addTearDown(workbench.close);
    addTearDown(floating.close);
    return MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appLocalizationsSupportedLocales,
      home: RightToolsLifecycle(
        data: RightToolsLifecycleData(
          scope: const WorkspaceToolsScopeState(),
          fileTreeCubit: null,
          pokeOnTurnEnd: () {},
          ensureFileTreeReady: () {},
          selectedGitRoot: selectedRoot,
        ),
        child: MultiRepositoryProvider(
          providers: [
            RepositoryProvider<GitRepoStore>.value(value: store),
            RepositoryProvider<WorkbenchEditorOpener>.value(
              value: WorkbenchEditorOpener(
                editor: editor,
                workbench: workbench,
                floating: floating,
                markdownViewModes: MarkdownViewModeStore(),
                readMarkdownOpenMode: () => MarkdownOpenMode.preview,
              ),
            ),
          ],
          child: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: aiSettings),
              BlocProvider.value(value: editor),
              BlocProvider.value(value: workbench),
            ],
            child: Scaffold(body: child),
          ),
        ),
      ),
    );
  }

  testWidgets('reports the active root on mount and selector switch', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a', '/repo-b'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 未选择时默认首个 root。
    expect(selectedRoot.value, '/repo-a');

    await tester.tap(find.byTooltip('/repo-b'));
    await tester.pumpAndSettle();
    expect(selectedRoot.value, '/repo-b');
  });

  testWidgets('reports fallback root when the selection is removed', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a', '/repo-b'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('/repo-b'));
    await tester.pumpAndSettle();
    expect(selectedRoot.value, '/repo-b');

    // 选中项从工作区移除 → 回退首个 root 并重新上报。
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(selectedRoot.value, '/repo-a');
  });

  testWidgets('offers git initialization for the selected root', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a', '/repo-b'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Create Git repository'), findsOneWidget);

    await tester.tap(find.byTooltip('/repo-b'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create Git repository'));
    await tester.pumpAndSettle();

    expect(_EmptyGitStub.initCalls, ['/repo-b']);
  });

  testWidgets('disables git initialization while it is in progress', (
    tester,
  ) async {
    _EmptyGitStub.initCompleter = Completer<void>();
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    final button = find.widgetWithText(TextButton, 'Create Git repository');
    await tester.tap(button);
    await tester.pump();

    expect(tester.widget<TextButton>(button).onPressed, isNull);
  });

  testWidgets('lists changed submodules and switches to the submodule repo', (
    tester,
  ) async {
    final stub = _SubmoduleGitStub()..submoduleInitialized = true;
    serviceFactory = () => stub;
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Submodules'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('git-submodule-chip:packages/sub')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('git-submodule-chip:packages/sub')),
    );
    await tester.pumpAndSettle();

    expect(find.text('file.dart'), findsOneWidget);
    expect(selectedRoot.value, '/repo-a/packages/sub');
  });

  testWidgets('selecting the parent root returns to the parent repository', (
    tester,
  ) async {
    final stub = _SubmoduleGitStub()..submoduleInitialized = true;
    serviceFactory = () => stub;
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a', '/repo-b'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('git-submodule-chip:packages/sub')),
    );
    await tester.pumpAndSettle();
    expect(selectedRoot.value, '/repo-a/packages/sub');

    await tester.tap(find.byTooltip('/repo-a'));
    await tester.pumpAndSettle();
    expect(selectedRoot.value, '/repo-a');
    expect(find.text('file.dart'), findsNothing);
  });

  testWidgets('hides the submodule row when no submodule changed', (
    tester,
  ) async {
    serviceFactory = _EmptyGitStub.new;
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Submodules'), findsNothing);
  });

  testWidgets('tapping a submodule row opens its repository instead of a diff', (
    tester,
  ) async {
    final stub = _SubmoduleGitStub()..submoduleInitialized = true;
    serviceFactory = () => stub;
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('changes:file:packages/sub')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(selectedRoot.value, '/repo-a/packages/sub');
    expect(stub.diffCalls, isEmpty);
    expect(find.text('file.dart'), findsOneWidget);
  });

  testWidgets('shows the uninitialized hint for an uninitialized submodule', (
    tester,
  ) async {
    final stub = _SubmoduleGitStub();
    serviceFactory = () => stub;
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('git-submodule-chip:packages/sub')),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Submodule not initialized'), findsOneWidget);
    expect(find.text('Create Git repository'), findsNothing);
  });

  testWidgets('initializes an uninitialized submodule', (tester) async {
    final stub = _SubmoduleGitStub();
    serviceFactory = () => stub;
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('git-submodule-chip:packages/sub')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Initialize submodule'));
    await tester.pumpAndSettle();

    expect(stub.initSubmoduleCalls, ['/repo-a:packages/sub']);
    expect(find.text('file.dart'), findsOneWidget);
  });

  testWidgets('shows a pointer banner for a clean submodule', (tester) async {
    final stub = _SubmoduleGitStub()
      ..submoduleInitialized = true
      ..pointerChanged = true
      ..submoduleClean = true;
    serviceFactory = () => stub;
    await tester.pumpWidget(
      wrap(
        GitSourceControlPanel(
          roots: const ['/repo-a'],
          workContext: workContext,
          workspaceId: 'ws-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('git-submodule-chip:packages/sub')),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('pointer changed in the parent repository'),
      findsOneWidget,
    );
    // 已加载且干净的子模块不应显示脏点（仅父指针移动，子模块本身无变更）。
    expect(
      find.byKey(const ValueKey('git-submodule-dot:packages/sub')),
      findsNothing,
    );
  });
}
