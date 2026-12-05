import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/workspace/target_liveness.dart';
import 'package:teampilot_common/agent_id.dart';

import '../support/in_memory_filesystem.dart';

class _FixedLiveness implements TargetLiveness {
  _FixedLiveness(this._alive);

  final Set<String> _alive;

  @override
  Future<bool> isAlive(String targetId) async => _alive.contains(targetId);
}

void main() {
  test('remapWorkspaceTarget rewrites folders, pins, and sessions', () async {
    final tmp = await Directory.systemTemp.createTemp('fs_repo_remap_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: tmp.path,
      storage: fakeHomeStorage(),
    );

    final ws = await repo.createWorkspace([
      const WorkspaceFolder(path: '/local'),
      const WorkspaceFolder(path: '/remote', targetId: 'ssh:old'),
    ]);
    await repo.updateWorkspaceMemberPlacement(
      ws.workspaceId,
      'team-a',
      targets: const {'team-lead': 'local', 'dev': 'ssh:old'},
    );
    final beforeWs = (await repo.loadWorkspaces()).single;
    expect(beforeWs.memberPlacementInitializedByTeam['team-a'], isTrue);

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
    expect(session.folders.any((f) => f.targetId == 'ssh:old'), isTrue);
    expect(session.memberTargets['dev'], 'ssh:old');

    await repo.remapWorkspaceTarget(
      ws.workspaceId,
      fromTargetId: 'ssh:old',
      toTargetId: 'ssh:new',
      liveness: _FixedLiveness({'ssh:new', 'local', 'ssh:old'}),
    );

    final reloadedWs = (await repo.loadWorkspaces()).single;
    expect(reloadedWs.folders.map((f) => f.targetId), ['local', 'ssh:new']);
    expect(reloadedWs.memberTargetsByTeam['team-a']?['dev'], 'ssh:new');
    expect(reloadedWs.memberPlacementInitializedByTeam['team-a'], isTrue);

    final reloadedSessions = await repo.loadSessionsForWorkspace(
      ws.workspaceId,
    );
    expect(reloadedSessions, hasLength(1));
    final reloadedSession = reloadedSessions.single;
    expect(reloadedSession.folders.any((f) => f.targetId == 'ssh:new'), isTrue);
    expect(
      reloadedSession.folders.any((f) => f.targetId == 'ssh:old'),
      isFalse,
    );
    expect(reloadedSession.memberTargets['dev'], 'ssh:new');
  });

  test('remapWorkspaceTarget throws when from target is unused', () async {
    final tmp = await Directory.systemTemp.createTemp('fs_repo_remap_unused_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: tmp.path,
      storage: fakeHomeStorage(),
    );

    final ws = await repo.createWorkspace([
      const WorkspaceFolder(path: '/local'),
    ]);

    expect(
      () => repo.remapWorkspaceTarget(
        ws.workspaceId,
        fromTargetId: 'ssh:gone',
        toTargetId: 'ssh:new',
        liveness: _FixedLiveness({'ssh:new', 'local'}),
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'Nothing to remap for target "ssh:gone"',
        ),
      ),
    );
  });

  test(
    'remapWorkspaceTarget rejects dead destination before writing',
    () async {
      final tmp = await Directory.systemTemp.createTemp('fs_repo_remap_dead_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );

      final ws = await repo.createWorkspace([
        const WorkspaceFolder(path: '/local'),
        const WorkspaceFolder(path: '/remote', targetId: 'ssh:old'),
      ]);
      await repo.updateWorkspaceMemberPlacement(
        ws.workspaceId,
        'team-a',
        targets: const {'team-lead': 'ssh:old'},
      );

      expect(
        () => repo.remapWorkspaceTarget(
          ws.workspaceId,
          fromTargetId: 'ssh:old',
          toTargetId: 'ssh:dead',
          liveness: _FixedLiveness({'local', 'ssh:old'}),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Destination target "ssh:dead" is not available',
          ),
        ),
      );

      final unchanged = (await repo.loadWorkspaces()).single;
      expect(unchanged.folders.map((f) => f.targetId), ['local', 'ssh:old']);
      expect(unchanged.memberTargetsByTeam['team-a']?['team-lead'], 'ssh:old');
    },
  );

  test(
    'remapWorkspaceTarget returns all sessions: rewritten plus untouched',
    () async {
      final tmp = await Directory.systemTemp.createTemp(
        'fs_repo_remap_partial_',
      );
      addTearDown(() => tmp.deleteSync(recursive: true));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );

      final ws = await repo.createWorkspace([
        const WorkspaceFolder(path: '/local'),
      ]);
      // Untouched session: created before the ssh folder existed, so it never
      // references ssh:old.
      final untouched = (await repo.createSession(ws.workspaceId)).session;
      await repo.updateWorkspaceFolders(ws.workspaceId, [
        const WorkspaceFolder(path: '/local'),
        const WorkspaceFolder(path: '/remote', targetId: 'ssh:old'),
      ]);
      await repo.updateWorkspaceMemberPlacement(
        ws.workspaceId,
        'team-a',
        targets: const {'dev': 'ssh:old'},
      );
      final hit = (await repo.createSession(
        ws.workspaceId,
        sessionTeam: 'team-a',
        rosterMembers: const [TeamMemberConfig(id: 'dev', name: 'Dev')],
        memberClis: {'dev': const AgentId('claude')},
      )).session;
      expect(hit.memberTargets['dev'], 'ssh:old');

      final result = await repo.remapWorkspaceTarget(
        ws.workspaceId,
        fromTargetId: 'ssh:old',
        toTargetId: 'ssh:new',
        liveness: _FixedLiveness({'ssh:new', 'local', 'ssh:old'}),
      );

      final byId = {for (final s in result.sessions) s.sessionId: s};
      expect(result.sessions, hasLength(2));
      final rewritten = byId[hit.sessionId]!;
      expect(rewritten.memberTargets['dev'], 'ssh:new');
      final kept = byId[untouched.sessionId]!;
      expect(kept.memberTargets, isEmpty);
      expect(kept.folders.map((f) => f.targetId), ['local']);
      expect(kept.updatedAt, untouched.updatedAt);
    },
  );
}
