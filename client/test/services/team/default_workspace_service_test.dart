import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/launch_profile/team/team_roster_editor.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/expert_hub/builtin_member_templates.dart';
import 'package:teampilot/services/expert_hub/expert_hub_catalog.dart';
import 'package:teampilot/services/expert_hub/expert_hub_source.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/team_config/default_workspace_service.dart';
import 'package:teampilot/utils/workspace/workspace_path_utils.dart';

import '../../support/post_frame_test_harness.dart';

/// Offline source returning only the built-in experts so roster slots
/// (`teampilot/builtin/*`) materialize without touching the network.
class _BuiltinExpertSource implements ExpertHubSource {
  @override
  Future<List<DiscoverableMember>> fetchMembers({
    bool forceRefresh = false,
  }) async => builtinExpertMembers();

  @override
  Future<List<String>> categories({bool forceRefresh = false}) async =>
      const [];
}

ExpertHubCatalog _builtinCatalog() =>
    ExpertHubCatalog(source: _BuiltinExpertSource());

void main() {
  late Directory base;

  setUp(() async {
    setUpTestAppStorage();
    base = Directory.systemTemp.createTempSync('default_workspace_');
    DefaultWorkspaceDirectory.setForTesting(p.join(base.path, 'Documents'));
  });

  tearDown(() {
    tearDownTestAppStorage();
    if (base.existsSync()) base.deleteSync(recursive: true);
  });

  test(
    'seed creates Default workspace with personal and team sessions',
    () async {
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        storage: testHomeStorage,
      );
      final team = const TeamRosterEditor().defaultNativeTeam();

      final workspace = await DefaultWorkspaceService.seed(
        repo,
        defaultTeam: team,
        storage: testHomeStorage,
        catalog: _builtinCatalog(),
      );

      expect(workspace.display, DefaultWorkspaceService.defaultDisplay);
      expect(
        workspace.firstFolderPath,
        normalizeWorkspacePath(
          p.join(base.path, 'Documents', 'TeamPilot'),
          usesPosixPaths: false,
        ),
      );
      expect(workspace.defaultProfileId, isEmpty);

      final sessions = await repo.loadSessions();
      final workspaceSessions = sessions
          .where((s) => s.workspaceId == workspace.workspaceId)
          .toList();
      expect(workspaceSessions, hasLength(2));

      final personal = workspaceSessions.singleWhere(
        (s) => s.sessionTeam.isEmpty,
      );
      expect(personal.profileId, isEmpty);

      final teamSession = workspaceSessions.singleWhere(
        (s) => s.sessionTeam == team.id,
      );
      expect(teamSession.members, isNotEmpty);
    },
  );

  test('seed is idempotent', () async {
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      storage: testHomeStorage,
    );
    final team = const TeamRosterEditor().defaultNativeTeam();

    await DefaultWorkspaceService.seed(
      repo,
      defaultTeam: team,
      storage: testHomeStorage,
      catalog: _builtinCatalog(),
    );
    await DefaultWorkspaceService.seed(
      repo,
      defaultTeam: team,
      storage: testHomeStorage,
      catalog: _builtinCatalog(),
    );

    final workspaces = await repo.loadWorkspaces();
    expect(workspaces, hasLength(1));
    final sessions = await repo.loadSessions();
    expect(
      sessions.where((s) => s.workspaceId == workspaces.single.workspaceId),
      hasLength(2),
    );
  });

  test('ensureDefault stamps ssh home as folder targetId', () async {
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      storage: testHomeStorage,
    );
    final team = const TeamRosterEditor().defaultNativeTeam();
    final home = RuntimeTarget.ssh('p1', label: 'box');

    await DefaultWorkspaceService.ensureDefault(
      repo,
      defaultTeam: team,
      home: home,
      storage: testHomeStorage,
      catalog: _builtinCatalog(),
    );

    final workspaces = await repo.loadWorkspaces();
    expect(workspaces, isNotEmpty);
    expect(workspaces.first.folders.first.targetId, 'ssh:p1');
  });

  test('ensureDefault uses home/TeamPilot path for ssh home', () async {
    final remoteHome = Directory(p.join(base.path, 'remote-home'))
      ..createSync();
    final appData = Directory(p.join(base.path, 'app-data'))..createSync();
    installTestHomeStorage(
      filesystem: LocalFilesystem(
        pathContext: AppPaths.pathContextForDataRoot(remoteHome.path),
      ),
      paths: AppPaths(appData.path),
      home: remoteHome.path,
      cwd: remoteHome.path,
    );
    DefaultWorkspaceDirectory.setForTesting(p.join(base.path, 'Documents'));

    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      storage: testHomeStorage,
    );
    final team = const TeamRosterEditor().defaultNativeTeam();
    final home = RuntimeTarget.ssh('p1', label: 'box');

    await DefaultWorkspaceService.ensureDefault(
      repo,
      defaultTeam: team,
      home: home,
      storage: testHomeStorage,
      catalog: _builtinCatalog(),
    );

    final workspaces = await repo.loadWorkspaces();
    expect(workspaces, isNotEmpty);
    expect(
      workspaces.first.folders.first.path,
      normalizeWorkspacePath(
        p.join(remoteHome.path, 'TeamPilot'),
        usesPosixPaths: true,
      ),
    );
    expect(workspaces.first.folders.first.targetId, 'ssh:p1');
    expect(
      Directory(p.join(remoteHome.path, 'TeamPilot')).existsSync(),
      isTrue,
    );
  });

  test('ensureDefault uses home/TeamPilot path for termux home', () async {
    final termuxHome = Directory(p.join(base.path, 'termux-home'))
      ..createSync();
    final appData = Directory(p.join(base.path, 'termux-app-data'))
      ..createSync();
    installTestHomeStorage(
      filesystem: LocalFilesystem(
        pathContext: AppPaths.pathContextForDataRoot(termuxHome.path),
      ),
      paths: AppPaths(appData.path),
      home: termuxHome.path,
      cwd: termuxHome.path,
    );
    DefaultWorkspaceDirectory.setForTesting(p.join(base.path, 'Documents'));

    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      storage: testHomeStorage,
    );
    final team = const TeamRosterEditor().defaultNativeTeam();
    final home = RuntimeTarget.termux();

    await DefaultWorkspaceService.ensureDefault(
      repo,
      defaultTeam: team,
      home: home,
      storage: testHomeStorage,
      catalog: _builtinCatalog(),
    );

    final workspaces = await repo.loadWorkspaces();
    expect(workspaces, isNotEmpty);
    expect(
      workspaces.first.folders.first.path,
      normalizeWorkspacePath(
        p.join(termuxHome.path, 'TeamPilot'),
        usesPosixPaths: true,
      ),
    );
    expect(workspaces.first.folders.first.targetId, 'termux:default');
    expect(
      Directory(p.join(termuxHome.path, 'TeamPilot')).existsSync(),
      isTrue,
    );
  });

  test('ensureDefault is idempotent and reports no mutation', () async {
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      storage: testHomeStorage,
    );
    final team = const TeamRosterEditor().defaultNativeTeam();

    final first = await DefaultWorkspaceService.ensureDefault(
      repo,
      defaultTeam: team,
      storage: testHomeStorage,
      catalog: _builtinCatalog(),
    );
    expect(first, isTrue);

    final workspaces = await repo.loadWorkspaces();
    final again = await DefaultWorkspaceService.ensureDefault(
      repo,
      defaultTeam: team,
      knownWorkspaces: workspaces,
      storage: testHomeStorage,
      catalog: _builtinCatalog(),
    );
    expect(again, isFalse);
  });
}
