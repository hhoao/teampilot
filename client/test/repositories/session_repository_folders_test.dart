import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot_common/agent_id.dart';

import '../support/in_memory_filesystem.dart';

void main() {
  test(
    'createWorkspace persists local folders and always creates new',
    () async {
      final tmp = await Directory.systemTemp.createTemp('fs_repo_folders_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );

      final ws = await repo.createWorkspace([
        const WorkspaceFolder(path: '/main'),
        const WorkspaceFolder(path: '/x'),
      ]);
      expect(ws.folders.map((f) => f.path), ['/main', '/x']);
      expect(
        ws.folders.every((f) => f.targetId == WorkspaceFolder.localTargetId),
        isTrue,
      );

      final second = await repo.createWorkspace([
        const WorkspaceFolder(path: '/main'),
        const WorkspaceFolder(path: '/y'),
      ]);
      expect(second.workspaceId, isNot(ws.workspaceId));
      expect(second.folders.map((f) => f.path), ['/main', '/y']);
      expect((await repo.loadWorkspaces()).length, 2);
    },
  );

  test(
    'createSession inherits workspace folders; workingDirectory overrides first',
    () async {
      final tmp = await Directory.systemTemp.createTemp('fs_repo_folders_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );

      final ws = await repo.createWorkspace([
        const WorkspaceFolder(path: '/main'),
        const WorkspaceFolder(path: '/x'),
      ]);
      final inherited = (await repo.createSession(ws.workspaceId)).session;
      expect(inherited.folders.map((f) => f.path), ['/main', '/x']);

      final overridden = (await repo.createSession(
        ws.workspaceId,
        workingDirectory: '/override',
      )).session;
      expect(overridden.folders.map((f) => f.path), [
        '/override',
        '/main',
        '/x',
      ]);
    },
  );

  test('updateWorkspaceFolders rewrites folders', () async {
    final tmp = await Directory.systemTemp.createTemp('fs_repo_folders_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: tmp.path,
      storage: fakeHomeStorage(),
    );

    final ws = await repo.createWorkspace([
      const WorkspaceFolder(path: '/main'),
      const WorkspaceFolder(path: '/x'),
    ]);
    await repo.updateWorkspaceFolders(ws.workspaceId, [
      const WorkspaceFolder(path: '/main2'),
      const WorkspaceFolder(path: '/y'),
      const WorkspaceFolder(path: '/z'),
    ]);
    final reloaded = (await repo.loadWorkspaces()).single;
    expect(reloaded.folders.map((f) => f.path), ['/main2', '/y', '/z']);
  });

  test(
    'updateWorkspaceFolders can stamp all folders with one target',
    () async {
      final tmp = await Directory.systemTemp.createTemp('fs_repo_folders_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );

      final ws = await repo.createWorkspace([
        const WorkspaceFolder(path: '/main'),
        const WorkspaceFolder(path: '/x'),
      ]);
      expect(ws.folders.every((f) => f.targetId == 'local'), isTrue);

      await repo.updateWorkspaceFolders(ws.workspaceId, [
        for (final f in ws.folders) f.copyWith(targetId: 'ssh:p1'),
      ]);
      final reloaded = (await repo.loadWorkspaces()).single;
      expect(reloaded.folders.map((f) => f.path), ['/main', '/x']);
      expect(reloaded.folders.every((f) => f.targetId == 'ssh:p1'), isTrue);
    },
  );

  test('createSession allows personal launch on mixed workspace', () async {
    final tmp = await Directory.systemTemp.createTemp('fs_repo_folders_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: tmp.path,
      storage: fakeHomeStorage(),
    );

    final ws = await repo.createWorkspace([
      const WorkspaceFolder(path: '/local'),
      const WorkspaceFolder(path: '/remote', targetId: 'ssh:p1'),
    ]);

    final session = (await repo.createSession(
      ws.workspaceId,
      workingDirectory: '/remote',
    )).session;
    expect(session.folders.first.path, '/remote');
    expect(session.folders.last.path, '/local');
  });

  test(
    'createSession rejects mixed workspace when placement not initialized',
    () async {
      final tmp = await Directory.systemTemp.createTemp('fs_repo_folders_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );

      final ws = await repo.createWorkspace([
        const WorkspaceFolder(path: '/local'),
        const WorkspaceFolder(path: '/remote', targetId: 'ssh:p1'),
      ]);

      expect(
        () => repo.createSession(
          ws.workspaceId,
          sessionTeam: 'team-a',
          rosterMembers: const [
            TeamMemberConfig(id: 'team-lead', name: 'team-lead'),
          ],

          memberClis: {'team-lead': const AgentId('claude')},
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'mixed_workspace_member_placement_uninitialized',
          ),
        ),
      );
    },
  );

  test(
    'updateWorkspaceFolders clears init flags when host set changes to mixed',
    () async {
      final tmp = await Directory.systemTemp.createTemp('fs_repo_folders_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );

      final ws = await repo.createWorkspace([
        const WorkspaceFolder(path: '/local'),
      ]);
      await repo.updateWorkspaceMemberPlacement(
        ws.workspaceId,
        'team-a',
        targets: const {'team-lead': 'local'},
      );
      expect(
        (await repo.loadWorkspaces())
            .single
            .memberPlacementInitializedByTeam['team-a'],
        isTrue,
      );

      await repo.updateWorkspaceFolders(ws.workspaceId, [
        const WorkspaceFolder(path: '/local'),
        const WorkspaceFolder(path: '/remote', targetId: 'ssh:p1'),
      ]);

      final reloaded = (await repo.loadWorkspaces()).single;
      // Explicit false survives load-time infer so users must re-confirm.
      expect(reloaded.memberPlacementInitializedByTeam['team-a'], isFalse);
    },
  );

  test('createSession snapshots workspace team targets immutably', () async {
    final tmp = await Directory.systemTemp.createTemp('fs_repo_folders_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: tmp.path,
      storage: fakeHomeStorage(),
    );

    final ws = await repo.createWorkspace([
      const WorkspaceFolder(path: '/local'),
      const WorkspaceFolder(path: '/remote', targetId: 'ssh:p1'),
    ]);
    await repo.updateWorkspaceMemberPlacement(
      ws.workspaceId,
      'team-a',
      targets: const {'team-lead': 'local'},
    );
    final session = (await repo.createSession(
      ws.workspaceId,
      sessionTeam: 'team-a',
      rosterMembers: const [
        TeamMemberConfig(id: 'team-lead', name: 'team-lead'),
      ],

      memberClis: {'team-lead': const AgentId('claude')},
    )).session;
    expect(session.memberTargets['team-lead'], 'local');

    await repo.updateWorkspaceMemberTargets(
      ws.workspaceId,
      'team-a',
      targets: const {'team-lead': 'ssh:p1'},
    );
    final reloaded = (await repo.loadSessions()).single;
    expect(reloaded.memberTargets['team-lead'], 'local');
  });

  test('updateWorkspaceFolders replaces folders wholesale', () async {
    final tmp = await Directory.systemTemp.createTemp('fs_repo_folders_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: tmp.path,
      storage: fakeHomeStorage(),
    );

    final ws = await repo.createWorkspace([
      const WorkspaceFolder(path: '/main'),
    ]);
    await repo.updateWorkspaceFolders(ws.workspaceId, [
      const WorkspaceFolder(path: '/a', targetId: 'wsl:Ubuntu'),
      const WorkspaceFolder(path: '/b', targetId: 'wsl:Ubuntu'),
    ]);
    final reloaded = (await repo.loadWorkspaces()).single;
    expect(reloaded.folders.map((f) => f.path), ['/a', '/b']);
    expect(reloaded.folders.every((f) => f.targetId == 'wsl:Ubuntu'), isTrue);
  });

  test('mixed topology via per-folder targets', () async {
    final tmp = await Directory.systemTemp.createTemp('fs_repo_folders_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: tmp.path,
      storage: fakeHomeStorage(),
    );

    final ws = await repo.createWorkspace([
      const WorkspaceFolder(path: '/local'),
      const WorkspaceFolder(path: '/remote', targetId: 'ssh:p1'),
    ]);
    expect(ws.folders.first.targetId, WorkspaceFolder.localTargetId);
    expect(ws.folders.last.targetId, 'ssh:p1');
  });

  test(
    'createSession seeds remembered mixed-workspace member targets',
    () async {
      final tmp = await Directory.systemTemp.createTemp('fs_repo_folders_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );

      final ws = await repo.createWorkspace([
        const WorkspaceFolder(path: '/local'),
        const WorkspaceFolder(path: '/remote', targetId: 'ssh:p1'),
      ]);
      await repo.updateWorkspaceMemberPlacement(
        ws.workspaceId,
        'team-a',
        targets: const {'team-lead': 'local', 'dev': 'ssh:p1'},
      );

      final session = (await repo.createSession(
        ws.workspaceId,
        sessionTeam: 'team-a',
        rosterMembers: const [
          TeamMemberConfig(id: 'team-lead', name: 'team-lead'),
          TeamMemberConfig(id: 'dev', name: 'Dev'),
        ],

        memberClis: {
          'team-lead': const AgentId('claude'),
          'dev': const AgentId('claude'),
        },
      )).session;
      expect(session.memberTargets['team-lead'], 'local');
      expect(session.memberTargets['dev'], 'ssh:p1');
    },
  );

  test(
    'updateWorkspaceMemberPlacement writes targets and init flag together',
    () async {
      final tmp = await Directory.systemTemp.createTemp('fs_repo_folders_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );

      final ws = await repo.createWorkspace([
        const WorkspaceFolder(path: '/local'),
        const WorkspaceFolder(path: '/remote', targetId: 'ssh:p1'),
      ]);
      expect(ws.memberPlacementInitializedByTeam['team-a'], isNot(true));

      await repo.updateWorkspaceMemberPlacement(
        ws.workspaceId,
        'team-a',
        targets: const {
          'team-lead': 'local',
          'dev-0': 'local',
          'dev-1': 'ssh:p1',
        },
      );

      final reloaded = (await repo.loadWorkspaces()).single;
      expect(reloaded.memberTargetsByTeam['team-a']?['team-lead'], 'local');
      expect(reloaded.memberTargetsByTeam['team-a']?['dev-0'], 'local');
      expect(reloaded.memberTargetsByTeam['team-a']?['dev-1'], 'ssh:p1');
      expect(reloaded.memberPlacementInitializedByTeam['team-a'], isTrue);
    },
  );

  test(
    'updateWorkspaceMemberTargets leaves disk uninitialized; load may infer',
    () async {
      final tmp = await Directory.systemTemp.createTemp('fs_repo_folders_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );

      final ws = await repo.createWorkspace([
        const WorkspaceFolder(path: '/local'),
        const WorkspaceFolder(path: '/remote', targetId: 'ssh:p1'),
      ]);
      await repo.updateWorkspaceMemberTargets(
        ws.workspaceId,
        'team-a',
        targets: const {'team-lead': 'local'},
      );

      final reloaded = (await repo.loadWorkspaces()).single;
      expect(reloaded.memberTargetsByTeam['team-a']?['team-lead'], 'local');
      // Valid remembered targets are inferred initialized on load (migration).
      // Disk still lacks an explicit Machines save flag until placement save.
      expect(reloaded.memberPlacementInitializedByTeam['team-a'], isTrue);
    },
  );

  test(
    'updateWorkspaceFolders resets init flags when mixed folders move between present machines',
    () async {
      final tmp = await Directory.systemTemp.createTemp('fs_repo_folders_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );

      final ws = await repo.createWorkspace([
        const WorkspaceFolder(path: '/local'),
        const WorkspaceFolder(path: '/a', targetId: 'ssh:p1'),
        const WorkspaceFolder(path: '/b', targetId: 'ssh:p2'),
        const WorkspaceFolder(path: '/c', targetId: 'ssh:p1'),
      ]);
      await repo.updateWorkspaceMemberPlacement(
        ws.workspaceId,
        'team-a',
        targets: const {'team-lead': 'local'},
      );
      expect(
        (await repo.loadWorkspaces())
            .single
            .memberPlacementInitializedByTeam['team-a'],
        isTrue,
      );

      // Move /a from ssh:p1 to ssh:p2: target set {local, ssh:p1, ssh:p2}
      // unchanged (ssh:p1 still held by /c), topology stays mixed — only the
      // new rule resets placement.
      await repo.updateWorkspaceFolders(ws.workspaceId, [
        const WorkspaceFolder(path: '/local'),
        const WorkspaceFolder(path: '/a', targetId: 'ssh:p2'),
        const WorkspaceFolder(path: '/b', targetId: 'ssh:p2'),
        const WorkspaceFolder(path: '/c', targetId: 'ssh:p1'),
      ]);

      final reloaded = (await repo.loadWorkspaces()).single;
      expect(reloaded.memberPlacementInitializedByTeam['team-a'], isFalse);
    },
  );
}
