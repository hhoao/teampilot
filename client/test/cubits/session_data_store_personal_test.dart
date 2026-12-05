import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/session/session_data_store.dart';
import 'package:teampilot/repositories/launch_profile_repository.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import '../support/test_runtime_context.dart';
import '../support/in_memory_filesystem.dart';

void main() {
  late Directory tmp;
  late SessionRepository sessionRepo;
  late LaunchProfileRepository identityRepo;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('session_data_personal_');
    final paths = AppPaths(tmp.path);
    installTestHomeStorage(
      filesystem: LocalFilesystem(
        pathContext: AppPaths.pathContextForDataRoot(paths.basePath),
      ),
      paths: paths,
      home: tmp.path,
      cwd: tmp.path,
    );
    sessionRepo = SessionRepository(
      registry: AgentCatalog.instance,
      storage: fakeHomeStorage(),
    );
    identityRepo = LaunchProfileRepository(storage: fakeHomeStorage());
  });

  tearDown(() {
    resetTestHomeStorage();
    tmp.deleteSync(recursive: true);
  });

  test(
    'createWorkspaceWithFirstSession creates personal session without profile.json',
    () async {
      const primaryPath = '/tmp/personal-workspace';
      final store = SessionDataStore(storage: fakeHomeStorage());
      final base = store.deriveSnapshot(
        workspaces: const [],
        sessions: const [],
      );

      final result = await store.createWorkspaceWithFirstSession(
        base,
        [WorkspaceFolder(path: primaryPath)],
        sessionRepo,
        sessionTeamId: '',
        rosterMembers: const [],
        identityRepository: identityRepo,
      );

      final sessions = result.snapshot.sessions
          .where((s) => s.workspaceId == result.workspaceId)
          .toList();
      expect(sessions, hasLength(1));
      expect(sessions.first.sessionTeam, '');
      expect(sessions.first.cliTeamName, '');
      expect(sessions.first.members, isEmpty);

      final workspaces = result.snapshot.workspaces
          .where((p) => p.workspaceId == result.workspaceId)
          .toList();
      expect(workspaces, hasLength(1));
      expect(
        File(
          '${tmp.path}/workspace/workspaces/${result.workspaceId}/profile.json',
        ).existsSync(),
        isFalse,
      );
    },
  );

  test(
    'createWorkspaceWithFirstSession creates personal session on mixed workspace',
    () async {
      final store = SessionDataStore(storage: fakeHomeStorage());
      final base = store.deriveSnapshot(
        workspaces: const [],
        sessions: const [],
      );

      final result = await store.createWorkspaceWithFirstSession(
        base,
        const [
          WorkspaceFolder(path: '/local'),
          WorkspaceFolder(path: '/remote', targetId: 'ssh:p1'),
        ],
        sessionRepo,
        sessionTeamId: '',
        rosterMembers: const [],
        identityRepository: identityRepo,
      );

      final workspaces = result.snapshot.workspaces
          .where((p) => p.workspaceId == result.workspaceId)
          .toList();
      expect(workspaces, hasLength(1));
      expect(workspaces.first.folders, hasLength(2));

      final sessions = result.snapshot.sessions
          .where((s) => s.workspaceId == result.workspaceId)
          .toList();
      expect(sessions, hasLength(1));
      expect(sessions.first.sessionTeam, '');
    },
  );
}
