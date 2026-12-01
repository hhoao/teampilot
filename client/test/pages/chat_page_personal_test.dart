import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/editor_cubit.dart';
import 'package:teampilot/cubits/layout_cubit.dart';
import 'package:teampilot/cubits/member_presence_cubit.dart';
import 'package:teampilot/cubits/launch_profile_cubit.dart';
import 'package:teampilot/cubits/cli_presets_cubit.dart';
import 'package:teampilot/cubits/plugin_cubit.dart';
import 'package:teampilot/cubits/run_cubit.dart';
import 'package:teampilot/cubits/shortcut_cubit.dart';
import 'package:teampilot/cubits/worktree_cubit.dart';
import 'package:teampilot/cubits/workspace_landing_context_cubit.dart';
import 'package:teampilot/cubits/workspace_tools_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/landing_launch_context.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/pages/chat_page.dart';
import 'package:teampilot/pages/workspace_shell/workspace_shell.dart';
import 'package:teampilot/repositories/cli_presets_repository.dart';
import 'package:teampilot/repositories/plugin_repository.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/repositories/launch_profile_repository.dart';
import 'package:teampilot/services/file_tree/workspace_file_tree_store.dart';
import 'package:teampilot/services/git/git_repo_store.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/plugin/plugin_repo_service.dart';
import 'package:teampilot/services/chat/launch/config_profile_service.dart';
import 'package:teampilot/services/terminal/workspace_terminal_registry.dart';
import 'package:teampilot/services/workspace/workspace_tools_scope.dart';

import '../support/desktop_app_harness.dart';
import '../support/idle_run_platform.dart';
import '../support/in_memory_filesystem.dart';
import '../support/post_frame_test_harness.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

String _executable() => 'flashskyai';

void main() {
  setUp(() {
    setUpTestAppStorage();
  });

  tearDown(() {
    tearDownTestAppStorage();
  });

  testWidgets('ChatPage personal mode builds without selected team', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final appData = Directory.systemTemp.createTempSync('chat_personal_test_');
    addTearDown(() {
      if (appData.existsSync()) appData.deleteSync(recursive: true);
    });

    final teamCubit = LaunchProfileCubit(
      cliToolRegistry: AgentCatalog.instance,
      repository: LaunchProfileRepository(
        rootDir: appData.path,
        storage: testHomeStorage,
      ),
      sessionRepository: SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: appData.path,
        storage: testHomeStorage,
      ),
      storage: testHomeStorage,
      executableResolver: _executable,
      appDataBasePath: appData.path,
      configProfileService: ConfigProfileService(
        cliRegistry: AgentCatalog.instance,
        basePath: appData.path,
        storage: testHomeStorage,
      ),
    );
    addTearDown(() => teamCubit.close());

    await tester.runAsync(() => teamCubit.load());

    final sessionRepo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: appData.path,
      storage: testHomeStorage,
    );
    final chatCubit = ChatCubit(
      cliToolRegistry: AgentCatalog.instance,
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      storage: testHomeStorage,
      executableResolver: _executable,
      automationRepository: testAutomationRepository(),
      sessionRepository: sessionRepo,
    );
    addTearDown(() => chatCubit.close());

    final layoutCubit = LayoutCubit();
    addTearDown(() => layoutCubit.close());

    final editorCubit = EditorCubit(
      fs: LocalFilesystem(),
      storage: testHomeStorage,
    );
    addTearDown(() => editorCubit.close());

    final workbenchCubit = WorkbenchCubit();
    addTearDown(() => workbenchCubit.close());

    final runCubit = RunCubit(
      platform: IdleRunPlatform(),
      folders: const [WorkspaceFolder(path: '/tmp/personal-workspace')],
    );
    addTearDown(() => runCubit.close());

    final skillCubit = testSkillCubit();
    addTearDown(() => skillCubit.close());

    final pluginRepo = PluginRepository(storage: testHomeStorage);
    final pluginCubit = PluginCubit(
      storage: testHomeStorage,
      repository: pluginRepo,
      installService: pluginRepo.install,
      repoService: PluginRepoService(storage: testHomeStorage),
    );
    addTearDown(() => pluginCubit.close());

    final worktreeCubit = WorktreeCubit(storage: testHomeStorage);
    addTearDown(() => worktreeCubit.close());

    final presenceCubit = MemberPresenceCubit(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      storage: testHomeStorage,
    );
    chatCubit.bindPresenceCubit(presenceCubit);
    addTearDown(() => presenceCubit.close());

    final cliPresetsCubit = CliPresetsCubit(
      repository: CliPresetsRepository(
        fs: InMemoryFilesystem(),
        presetsPath: '/cli-presets.json',
      ),
    );
    cliPresetsCubit.emit(
      const CliPresetsState(status: CliPresetsLoadStatus.ready),
    );
    addTearDown(() => cliPresetsCubit.close());

    final sessionPreferencesCubit = (await tester.runAsync(
      testSessionPreferencesCubit,
    ))!;
    addTearDown(() => sessionPreferencesCubit.close());

    chatCubit.ingestWorkspaceSessionSnapshot(
      workspaces: [
        Workspace(
          workspaceId: 'personal-test',
          folders: [WorkspaceFolder(path: '/tmp/personal-workspace')],
          createdAt: 1,
        ),
      ],
      sessions: const [],
    );

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: appLocalizationsSupportedLocales,
        home: MultiRepositoryProvider(
          providers: [
            RepositoryProvider<GitRepoStore>(
              create: (_) => GitRepoStore(registry: AgentCatalog.instance),
            ),
            RepositoryProvider<WorkspaceFileTreeStore>(
              create: (_) => WorkspaceFileTreeStore(),
            ),
            RepositoryProvider<SessionRepository>.value(value: sessionRepo),
            RepositoryProvider<WorkspaceTerminalRegistry>(
              create: (_) => WorkspaceTerminalRegistry(),
            ),
          ],
          child: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: teamCubit),
              BlocProvider.value(value: chatCubit),
              BlocProvider.value(value: layoutCubit),
              BlocProvider.value(value: editorCubit),
              BlocProvider.value(value: workbenchCubit),
              BlocProvider.value(value: runCubit),
              BlocProvider.value(value: skillCubit),
              BlocProvider.value(value: pluginCubit),
              BlocProvider.value(value: worktreeCubit),
              BlocProvider.value(value: presenceCubit),
              BlocProvider.value(value: WorkspaceToolsCubit()),
              BlocProvider.value(value: cliPresetsCubit),
              BlocProvider.value(value: sessionPreferencesCubit),
              BlocProvider(
                create: (_) => ShortcutCubit(storage: testHomeStorage),
              ),
              BlocProvider(
                create: (_) => WorkspaceLandingContextCubit(
                  workspaceId: 'personal-test',
                  initial: const LandingLaunchContext(isPersonal: true),
                ),
              ),
            ],
            child: WorkspaceToolsScope(
              state: const WorkspaceToolsScopeState(resolving: false),
              child: Scaffold(
                body: ChatPage(
                  cwd: '/tmp/personal-workspace',
                  workspaceId: 'personal-test',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(teamCubit.state.isLoading, isFalse);
    expect(find.byType(WorkspaceShell), findsOneWidget);
  });
}
