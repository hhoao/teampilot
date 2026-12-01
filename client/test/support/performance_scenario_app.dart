import 'package:teampilot/services/provider_usage/managed_provider_cli_binding.dart';
import './ssh_connectivity_test_harness.dart';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teampilot/cubits/app_bootstrap_cubit.dart';
import 'package:teampilot/cubits/ai_feature_settings_cubit.dart';
import 'package:teampilot/cubits/app_provider_cubit.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/board_cubit.dart';
import 'package:teampilot/cubits/cli_presets_cubit.dart';
import 'package:teampilot/cubits/mailbox_cubit.dart';
import 'package:teampilot/cubits/managed_provider_cubit.dart';
import 'package:teampilot/cubits/managed_provider_usage_cubit.dart';
import 'package:teampilot/cubits/mcp_cubit.dart';
import 'package:teampilot/cubits/app_update_cubit.dart';
import 'package:teampilot/cubits/session_groups_cubit.dart';
import 'package:teampilot/cubits/ssh_connection_cubit.dart';
import 'package:teampilot/cubits/ssh_profile_cubit.dart';
import 'package:teampilot/repositories/cli_presets_repository.dart';
import 'package:teampilot/repositories/managed_provider_repository.dart';
import 'package:teampilot/repositories/managed_provider_usage_repository.dart';
import 'package:teampilot/repositories/mcp_repository.dart';
import 'package:teampilot/cubits/config_cubit.dart';
import 'package:teampilot/cubits/editor_cubit.dart';
import 'package:teampilot/cubits/extension_cubit.dart';
import 'package:teampilot/cubits/launch_profile_cubit.dart';
import 'package:teampilot/cubits/layout_cubit.dart';
import 'package:teampilot/cubits/llm_config_cubit.dart';
import 'package:teampilot/cubits/member_presence_cubit.dart';
import 'package:teampilot/cubits/notification_cubit.dart';
import 'package:teampilot/cubits/plugin_cubit.dart';
import 'package:teampilot/cubits/progress_activity_cubit.dart';
import 'package:teampilot/cubits/repo_clone_cubit.dart';
import 'package:teampilot/cubits/session_preferences_cubit.dart';
import 'package:teampilot/cubits/shortcut_cubit.dart';
import 'package:teampilot/cubits/floating_workspace/floating_workspace_cubit.dart';
import 'package:teampilot/cubits/workspace_tools_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/utils/session/workspace_tab_session_scope.dart';
import 'package:teampilot/app/ui_zoom_baseline.dart';
import 'package:teampilot/main.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/managed_provider.dart';
import 'package:teampilot/pages/home_workspace/workspace_chrome_commands.dart';
import 'package:teampilot/repositories/extension_repository.dart';
import 'package:teampilot/repositories/app_settings_repository.dart';
import 'package:teampilot/repositories/plugin_repository.dart';
import 'package:teampilot/repositories/session_preferences_repository.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/repositories/ssh_known_host_repository.dart';
import 'package:teampilot/repositories/ssh_profile_repository.dart';
import 'package:teampilot/repositories/workspace_project_config_repository.dart';
import 'package:teampilot/router/app_router.dart';
import 'package:teampilot/services/app/connection_mode_service.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/services/commands/command_bus.dart';
import 'package:teampilot/services/commands/run_command_registrar.dart';
import 'package:teampilot/services/commands/workspace_search_command_registrar.dart';
import 'package:teampilot/services/commands/workspace_content_search_command_registrar.dart';
import 'package:teampilot/services/extension/builtin_manifests.dart';
import 'package:teampilot/services/extension/extension_acquisition_engine.dart';
import 'package:teampilot/services/extension/extension_detector.dart';
import 'package:teampilot/services/git/git_command_runner.dart';
import 'package:teampilot/services/git/git_repo_store.dart';
import 'package:teampilot/services/file_tree/workspace_file_tree_store.dart';
import 'package:teampilot/services/home_workspace/home_workspace_ui_cache.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/plugin/plugin_repo_service.dart';
import 'package:teampilot/services/run/workspace_run_platform_factory.dart';
import 'package:teampilot/services/ssh/ssh_client_factory.dart';
import 'package:teampilot/services/ssh/ssh_connection_events.dart';
import 'package:teampilot/services/ssh/ssh_profile_connection_coordinator.dart';
import 'package:teampilot/services/provider_usage/managed_provider_secret_store.dart';
import 'package:teampilot/services/provider_usage/managed_provider_usage_adapter.dart';
import 'package:teampilot/services/provider_usage/managed_provider_usage_coordinator.dart';
import 'package:teampilot/services/provider_usage/managed_provider_usage_registry.dart';
import 'package:teampilot/services/storage/home_target_controller.dart';
import 'package:teampilot/services/workspace/repo_clone_service.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot/services/terminal/terminal_transport_factory.dart';
import 'package:teampilot/services/terminal/workspace_shell_connector.dart';
import 'package:teampilot/services/terminal/workspace_terminal_registry.dart';
import 'package:teampilot/services/workspace/workspace_run_registry.dart';
import 'package:teampilot/services/workspace/workspace_tools_scope_registry.dart';
import 'package:teampilot/services/workspace/workspace_session_groups_registry.dart';
import 'package:teampilot/services/workspace/workspace_worktree_registry.dart';

import '../support/in_memory_filesystem.dart';
import '../support/post_frame_test_harness.dart';
import '../support/test_git_command_runner.dart';
import '../support/test_home_target_controller.dart';
import 'package:teampilot/services/host/app_provider_repository_factory.dart';

const performanceTestExecutable = 'flashskyai';

class PerformanceScenarioApp {
  PerformanceScenarioApp({
    required this.sessionRepository,
    required this.homeWorkspaceUiCache,
  });

  final SessionRepository sessionRepository;
  final HomeWorkspaceUiCache homeWorkspaceUiCache;

  static Future<PerformanceScenarioApp> create() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    final repoDir = await Directory.systemTemp.createTemp('perf_sess_repo_');
    final cache = HomeWorkspaceUiCache(storage: fakeHomeStorage());
    return PerformanceScenarioApp(
      sessionRepository: SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: repoDir.path,
        storage: fakeHomeStorage(),
      ),
      homeWorkspaceUiCache: cache,
    );
  }

  Future<void> warmCaches() => homeWorkspaceUiCache.warm();

  Widget build({
    required LaunchProfileCubit teamCubit,
    required SessionPreferencesCubit sessionPreferencesCubit,
    ChatCubit? chatCubit,
    LayoutCubit? layoutCubit,
  }) {
    final settings = InMemoryAppSettingsRepository(
      hasCompletedOnboarding: true,
    );
    final chat =
        chatCubit ??
        ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => performanceTestExecutable,
          automationRepository: testAutomationRepository(),
          storage: fakeHomeStorage(),
        );
    final workbench = WorkbenchCubit();
    final presence = MemberPresenceCubit(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      storage: fakeHomeStorage(),
    );
    chat.bindPresenceCubit(presence);
    final sshEvents = SshConnectionEvents();
    final sshCredentialStore = InMemorySshCredentialStore();
    final sshKnownHosts = InMemorySshKnownHostRepository();
    final sshClientFactory = SshClientFactory(
      credentialStore: sshCredentialStore,
      knownHostRepository: sshKnownHosts,
      events: sshEvents,
    );
    final extensionFs = InMemoryFilesystem();
    final extensionRepo = ExtensionRepository(
      fs: extensionFs,
      stateFilePath: '/test/extensions/state.json',
      manifests: builtInExtensionManifests(),
    );
    final workspaceRunRegistry = WorkspaceRunRegistry(
      storage: fakeHomeStorage(),
      platformFactory: WorkspaceRunPlatformFactory(
        storage: fakeHomeStorage(filesystem: extensionFs),
        extensionRepository: extensionRepo,
        projectConfigRepository: WorkspaceProjectConfigRepository(
          storage: fakeHomeStorage(filesystem: extensionFs),
        ),
        fs: extensionFs,
        detector: ExtensionDetector(
          processRunner: (e, a, {environment}) async =>
              ProcessResult(0, 1, '', ''),
        ),
      ),
    );
    final sshProfileConnectionCoordinator = SshProfileConnectionCoordinator(
      factory: sshClientFactory,
      events: sshEvents,
      profileResolver: (_) => null,
    );
    final managedProviderFs = InMemoryFilesystem();
    final managedUsageRepository = ManagedProviderUsageRepository(
      storage: fakeHomeStorage(filesystem: managedProviderFs),
      fs: managedProviderFs,
      cachePath: '/test/managed-provider-usage.json',
    );
    final managedProviderRepository = ManagedProviderRepository(
      storage: fakeHomeStorage(filesystem: managedProviderFs),
      fs: managedProviderFs,
      configPath: '/test/managed-providers.json',
      onProvidersDeleted: managedUsageRepository.deleteMany,
    );

    return BlocProvider(
      create: (_) {
        final bootstrap = AppBootstrapCubit();
        bootstrap.markAppReady(showOnboardingWizard: false);
        return bootstrap;
      },
      child: MultiRepositoryProvider(
        providers: [
          RepositoryProvider<AppSettingsRepository>.value(value: settings),
          RepositoryProvider<SessionRepository>.value(value: sessionRepository),
          RepositoryProvider<HomeWorkspaceUiCache>.value(
            value: homeWorkspaceUiCache,
          ),
          RepositoryProvider<ConnectionModeService>.value(
            value: ConnectionModeService(
              defaultTargetResolver: RuntimeTarget.local,
              hasSshProfiles: () => true,
            ),
          ),
          RepositoryProvider<HomeTargetController>.value(
            value: testHomeTargetController(),
          ),
          RepositoryProvider<GitCommandRunner>.value(
            value: const TestGitCommandRunner(),
          ),
          RepositoryProvider<WorkspaceTerminalRegistry>(
            create: (_) => WorkspaceTerminalRegistry(),
          ),
          RepositoryProvider<WorkspaceShellConnector>(
            create: (_) => WorkspaceShellConnector(
              executionCapabilities:
                  AgentCatalog.instance.executionCapabilities,
              transportFactory: TerminalTransportFactory(
                sshProfileRepository: SshProfileRepository(
                  storage: fakeHomeStorage(),
                ),
                sshCredentialStore: sshCredentialStore,
                sshKnownHostRepository: sshKnownHosts,
              ),
              sshProfileRepository: SshProfileRepository(
                storage: fakeHomeStorage(),
              ),
            ),
          ),
          RepositoryProvider<SshProfileRepository>(
            create: (_) => SshProfileRepository(storage: fakeHomeStorage()),
          ),
          RepositoryProvider<SshProfileRepository>(
            create: (_) => testSshProfileRepository(),
          ),
          RepositoryProvider<SshProfileConnectionCoordinator>.value(
            value: sshProfileConnectionCoordinator,
          ),
          RepositoryProvider<WorkspaceSessionGroupsRegistry>.value(
            value: WorkspaceSessionGroupsRegistry(
              storage: fakeHomeStorage(),
              cubitFactory: () => SessionGroupsCubit(
                storage: fakeHomeStorage(),
                knownSessionIds: () => {
                  for (final s in chat.state.sessions) s.sessionId,
                },
              ),
            ),
          ),
          RepositoryProvider<GitRepoStore>(
            create: (_) => GitRepoStore(registry: AgentCatalog.instance),
          ),
          RepositoryProvider<WorkspaceFileTreeStore>(
            create: (_) => WorkspaceFileTreeStore(),
          ),
          RepositoryProvider<WorkspaceWorktreeRegistry>(
            create: (_) => WorkspaceWorktreeRegistry(storage: testHomeStorage),
          ),
          RepositoryProvider<WorkspaceToolsScopeRegistry>(
            create: (_) => WorkspaceToolsScopeRegistry(),
          ),
          RepositoryProvider<CommandBus>(create: (_) => CommandBus()),
          RepositoryProvider<WorkspaceChromeCommands>(
            create: (_) => WorkspaceChromeCommands(),
          ),
          RepositoryProvider<UiZoomBaseline>(create: (_) => UiZoomBaseline()),
          RepositoryProvider<WorkspaceRunRegistry>.value(
            value: workspaceRunRegistry,
          ),
          RepositoryProvider<RunCommandHost>(create: (_) => RunCommandHost()),
          RepositoryProvider<WorkspaceSearchHost>(
            create: (_) => WorkspaceSearchHost(),
          ),
          RepositoryProvider<WorkspaceContentSearchHost>(
            create: (_) => WorkspaceContentSearchHost(),
          ),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: teamCubit),
            BlocProvider.value(value: chat),
            BlocProvider.value(value: presence),
            BlocProvider(create: (_) => ConfigCubit()),
            BlocProvider(
              create: (_) => LlmConfigCubit(
                appSettings: InMemoryAppSettingsRepository(),
                storage: fakeHomeStorage(),
                initialConfig: const LlmConfig(),
              ),
            ),
            BlocProvider(
              create: (_) => AppProviderCubit(
                cliToolRegistry: AgentCatalog.instance,
                storage: fakeHomeStorage(),
                repository: createAppProviderRepository(
                  linkedCredentialLookup: null,
                  basePath: Directory.systemTemp.path,
                  storage: fakeHomeStorage(),
                ),
              ),
            ),
            BlocProvider.value(value: layoutCubit ?? LayoutCubit()),
            BlocProvider.value(value: sessionPreferencesCubit),
            BlocProvider(
              create: (_) => AiFeatureSettingsCubit(repository: settings),
            ),
            BlocProvider(
              create: (_) => EditorCubit(
                storage: fakeHomeStorage(),
                fs: LocalFilesystem(),
              ),
            ),
            BlocProvider.value(value: workbench),
            BlocProvider(
              create: (_) => ExtensionCubit(
                extensionRepo,
                ExtensionAcquisitionEngine(
                  runner: (c) async =>
                      const CliInstallerCommandResult(exitCode: 0),
                ),
                detector: ExtensionDetector(
                  processRunner: (e, a, {environment}) async =>
                      ProcessResult(0, 1, '', ''),
                ),
              ),
            ),
            BlocProvider(create: (_) => WorkspaceToolsCubit()),
            BlocProvider(
              create: (_) => NotificationCubit(storage: fakeHomeStorage()),
            ),
            BlocProvider(
              create: (context) => ProgressActivityCubit(
                historyRecorder: context.read<NotificationCubit>(),
              ),
            ),
            // HomeShell listens to RepoCloneCubit; provide one over a fake
            // gateway so no real `git` process can spawn from perf scenarios.
            BlocProvider(
              create: (context) => RepoCloneCubit(
                progressActivityCubit: context.read<ProgressActivityCubit>(),
                service: _ScenarioRepoCloneGateway(),
              ),
            ),
            BlocProvider(create: (_) => FloatingWorkspaceCubit()),
            BlocProvider(
              create: (_) => ShortcutCubit(storage: fakeHomeStorage()),
            ),
            BlocProvider(create: (_) => testSkillCubit()),
            BlocProvider(
              create: (_) {
                final repo = PluginRepository(storage: fakeHomeStorage());
                return PluginCubit(
                  repository: repo,
                  installService: repo.install,
                  repoService: PluginRepoService(storage: fakeHomeStorage()),
                  storage: fakeHomeStorage(),
                );
              },
            ),
            BlocProvider(
              create: (_) =>
                  testAutomationCubit(sessionRepository: sessionRepository),
            ),
            BlocProvider(
              create: (_) => CliPresetsCubit(
                repository: CliPresetsRepository(
                  fs: InMemoryFilesystem(),
                  presetsPath: '/test/cli-presets.json',
                ),
              ),
            ),
            BlocProvider(
              create: (_) => MailboxCubit(
                busForScope: (scope) => scopedTeamBus(workbench, chat, scope),
              ),
            ),
            BlocProvider(
              create: (_) => BoardCubit(
                busForScope: (scope) => scopedTeamBus(workbench, chat, scope),
              ),
            ),
            BlocProvider(
              create: (_) {
                final storage = fakeHomeStorage();
                return McpCubit(
                  McpRepository(storage: storage),
                  storage: storage,
                  oauthService: testMcpOAuthService(storage: storage),
                );
              },
            ),
            BlocProvider(create: (_) => AppUpdateCubit(settings: settings)),
            BlocProvider(
              create: (_) => SshProfileCubit(
                profileRepository: SshProfileRepository(
                  storage: fakeHomeStorage(),
                ),
                credentialStore: InMemorySshCredentialStore(),
              ),
            ),
            BlocProvider(
              create: (_) => SshConnectionCubit(
                factory: sshClientFactory,
                coordinator: sshProfileConnectionCoordinator,
                connectivity: TestSshConnectivity(),
              ),
            ),
            BlocProvider(
              create: (_) => ManagedProviderCubit(
                binding: ManagedProviderCliBinding(
                  registry: AgentCatalog.instance,
                ),
                repository: managedProviderRepository,
              ),
            ),
            BlocProvider(
              create: (_) => ManagedProviderUsageCubit(
                coordinator: ManagedProviderUsageCoordinator(
                  providerRepository: managedProviderRepository,
                  usageRepository: managedUsageRepository,
                  registry: ManagedProviderUsageRegistry(),
                  credentials: _ScenarioProviderCredentials(),
                  http: _ScenarioProviderHttp(),
                ),
              ),
            ),
          ],
          child: AgentCatalogScope(
            registry: AgentCatalog.instance,
            child: const TeamPilotApp(),
          ),
        ),
      ),
    );
  }
}

class PerformanceFakeTerminalSession extends TerminalSession {
  PerformanceFakeTerminalSession({
    required super.fs,
    super.executable = performanceTestExecutable,
    super.scrollbackLines = 10000,
  }) : super(
         executionCapabilities: AgentCatalog.instance.executionCapabilities,
       );
}

/// No-op [RepoCloneGateway]: cancels immediately without spawning anything.
class _ScenarioRepoCloneGateway implements RepoCloneGateway {
  @override
  Future<RepoCloneResult> clone(
    RepoCloneRequest request, {
    required void Function(RepoCloneProgress progress) onProgress,
    required bool Function() isCancelled,
  }) async {
    return RepoCloneResult(
      outcome: RepoCloneOutcome.cancelled,
      destPath: request.parentDir,
    );
  }
}

class _ScenarioProviderCredentials implements ProviderCredentialResolver {
  @override
  Future<ManagedProviderCredentialScope> resolve(
    ManagedProvider provider,
  ) async => ManagedProviderCredentialScope(const {});
}

class _ScenarioProviderHttp implements ProviderUsageHttpClient {
  @override
  Future<ProviderUsageHttpResponse> send(ProviderUsageHttpRequest request) {
    return Future.error(StateError('HTTP unused in performance scenario'));
  }
}

Future<LaunchProfileCubit> createPerformanceTeamCubit(
  WidgetTester tester,
) async {
  final tmp = await tester.runAsync(
    () => Directory.systemTemp.createTemp('perf_teams_'),
  );
  final appData = await tester.runAsync(
    () => Directory.systemTemp.createTemp('perf_teams_app_'),
  );
  expect(tmp, isNotNull);
  expect(appData, isNotNull);
  final repository = testLaunchProfileRepository(tmp!);
  final cubit = LaunchProfileCubit(
    cliToolRegistry: AgentCatalog.instance,
    repository: repository,
    sessionRepository: SessionRepository(
      registry: AgentCatalog.instance,
      storage: fakeHomeStorage(),
    ),
    storage: fakeHomeStorage(),
    executableResolver: () => performanceTestExecutable,
    appDataBasePath: appData!.path,
  );
  await tester.runAsync(cubit.load);
  return cubit;
}

Future<SessionPreferencesCubit> createPerformanceSessionPreferences(
  WidgetTester tester,
) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await tester.runAsync(SharedPreferences.getInstance);
  expect(prefs, isNotNull);
  return SessionPreferencesCubit(
    cliToolRegistry: AgentCatalog.instance,
    repository: SessionPreferencesRepository(prefs!),
  );
}

Future<void> pumpPerformanceDesktopApp(
  WidgetTester tester,
  PerformanceScenarioApp scenario, {
  required LaunchProfileCubit teamCubit,
  required SessionPreferencesCubit sessionPreferencesCubit,
  ChatCubit? chatCubit,
}) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    scenario.build(
      teamCubit: teamCubit,
      sessionPreferencesCubit: sessionPreferencesCubit,
      chatCubit: chatCubit,
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> pumpPerformanceFrames(
  WidgetTester tester, {
  int count = 12,
  Duration step = const Duration(milliseconds: 50),
}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(step);
  }
}

void resetPerformanceRouterHome() {
  final location = appRouter.routerDelegate.currentConfiguration.uri.path;
  if (location != '/home-v2') {
    appRouter.go('/home-v2');
  }
}
