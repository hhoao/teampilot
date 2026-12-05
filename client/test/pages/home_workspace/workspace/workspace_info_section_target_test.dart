import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/launch_profile_cubit.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/pages/home_workspace/workspace/workspace_info_section.dart';
import 'package:teampilot/repositories/ssh_profile_repository.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/storage/home_target_controller.dart';
import 'package:teampilot/services/storage/runtime_target_registry.dart';
import 'package:teampilot/services/storage/targets_repository.dart';
import '../../../support/post_frame_test_harness.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

/// Reachability guard: the workspace folders editor is rendered by the *live*
/// workspace-settings body (WorkspaceInfoSection) — not an orphan view.
void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  testWidgets('WorkspaceInfoSection shows the workspace folders editor', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await _pumpWorkspaceInfo(
        tester,
        workspace: Workspace(
          workspaceId: 'w1',
          folders: const [WorkspaceFolder(path: '/proj')],
          createdAt: 1,
        ),
      );

      final l10n = await const AppLocalizationsCompatDelegate().load(
        const Locale('en'),
      );
      expect(find.text(l10n.workspace.foldersSectionTitle), findsOneWidget);
      expect(find.text(l10n.rootSandboxEnvOptInTitle), findsOneWidget);
      expect(find.text(l10n.injectSessionSshMcpTitle), findsNothing);
      expect(
        find.text(l10n.workspace.foldersAddOnAnotherMachine),
        findsOneWidget,
      );
    });
  });

  testWidgets(
    'WorkspaceInfoSection shows inject Session SSH MCP toggle for mixed topology',
    (tester) async {
      await tester.runAsync(() async {
        await _pumpWorkspaceInfo(
          tester,
          workspace: Workspace(
            workspaceId: 'w1',
            folders: const [
              WorkspaceFolder(path: '/proj'),
              WorkspaceFolder(path: '/home', targetId: 'ssh:home'),
            ],
            createdAt: 1,
          ),
        );

        final l10n = await const AppLocalizationsCompatDelegate().load(
          const Locale('en'),
        );
        expect(find.text(l10n.injectSessionSshMcpTitle), findsOneWidget);
      });
    },
  );

  testWidgets(
    'WorkspaceInfoSection shows inject Session SSH MCP toggle for remote-only ssh folders',
    (tester) async {
      await tester.runAsync(() async {
        await _pumpWorkspaceInfo(
          tester,
          workspace: Workspace(
            workspaceId: 'w1',
            folders: const [
              WorkspaceFolder(path: '/home', targetId: 'ssh:home'),
            ],
            createdAt: 1,
          ),
        );

        final l10n = await const AppLocalizationsCompatDelegate().load(
          const Locale('en'),
        );
        expect(find.text(l10n.injectSessionSshMcpTitle), findsOneWidget);
      });
    },
  );

  testWidgets(
    'WorkspaceInfoSection does not show per-team member machine cards',
    (tester) async {
      await tester.runAsync(() async {
        const team = TeamProfile(
          id: 'team-1',
          name: 'Alpha',
          members: [TeamMemberConfig(id: 'team-lead', name: 'Lead')],
        );
        await _pumpWorkspaceInfo(
          tester,
          workspace: Workspace(
            workspaceId: 'w1',
            folders: const [WorkspaceFolder(path: '/proj')],
            createdAt: 1,
            memberTargetsByTeam: const {
              'team-1': {'team-lead': 'local'},
              'team-2': {'team-lead': 'local'},
              'team-3': {'team-lead': 'local'},
            },
          ),
          identities: const [
            team,
            TeamProfile(
              id: 'team-2',
              name: 'Beta',
              members: [TeamMemberConfig(id: 'team-lead', name: 'Lead')],
            ),
            TeamProfile(
              id: 'team-3',
              name: 'Gamma',
              members: [TeamMemberConfig(id: 'team-lead', name: 'Lead')],
            ),
          ],
        );

        expect(find.text('Member machine assignment'), findsNothing);
        expect(find.text('成员机器分配'), findsNothing);
      });
    },
  );
}

Future<void> _pumpWorkspaceInfo(
  WidgetTester tester, {
  required Workspace workspace,
  List<TeamProfile> identities = const [],
}) async {
  final tmp = await Directory.systemTemp.createTemp('ws_info_target_');
  addTearDown(() => tmp.deleteSync(recursive: true));
  final fs = LocalFilesystem();
  final sshRepo = SshProfileRepository(
    rootDir: tmp.path,
    fs: fs,
    storage: testHomeStorage,
  );
  await sshRepo.save(
    const SshProfile(
      id: 'p1',
      name: 'Server A',
      host: '10.0.0.1',
      username: 'root',
    ),
  );
  final controller = HomeTargetController(
    registry: RuntimeTargetRegistry(
      repo: TargetsRepository(rootDir: tmp.path, fs: fs),
      sshProfileRepo: sshRepo,
      isWindows: false,
      isAndroid: false,
    ),
    current: RuntimeTarget.local,
    switchTo: (_) async {},
  );
  final chat = ChatCubit(
    cliToolRegistry: AgentCatalog.instance,
    executionCapabilities: AgentCatalog.instance.executionCapabilities,
    executableResolver: () => 'flashskyai',
    automationRepository: testAutomationRepository(),
    storage: testHomeStorage,
  );
  addTearDown(chat.close);
  final launchProfiles = LaunchProfileCubit(
    cliToolRegistry: AgentCatalog.instance,
    storage: testHomeStorage,
    repository: testLaunchProfileRepository(tmp),
    sessionRepository: SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: tmp.path,
      storage: testHomeStorage,
    ),
    executableResolver: () => 'claude',
  );
  addTearDown(launchProfiles.close);
  if (identities.isNotEmpty) {
    launchProfiles.applyState(
      LaunchProfileState(
        isLoading: false,
        identities: identities,
        selectedTeamId: identities.first.id,
      ),
    );
  }
  chat.ingestWorkspaceSessionSnapshot(
    workspaces: [workspace],
    sessions: const [],
  );

  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: appLocalizationsSupportedLocales,
      home: MultiRepositoryProvider(
        providers: [
          RepositoryProvider<HomeTargetController>.value(value: controller),
          RepositoryProvider<SshProfileRepository>.value(value: sshRepo),
          RepositoryProvider<SshProfileRepository>.value(
            value: sshRepo,
          ),
          RepositoryProvider<SessionRepository>.value(
            value: SessionRepository(
              registry: AgentCatalog.instance,
              rootDir: tmp.path,
              storage: testHomeStorage,
            ),
          ),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ChatCubit>.value(value: chat),
            BlocProvider<LaunchProfileCubit>.value(value: launchProfiles),
          ],
          child: Scaffold(body: WorkspaceInfoSection(workspace: workspace)),
        ),
      ),
    ),
  );
  await tester.pump();
  for (var i = 0; i < 40; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await tester.pump();
    if (find.text('Add other host directories').evaluate().isNotEmpty) {
      break;
    }
  }
}
