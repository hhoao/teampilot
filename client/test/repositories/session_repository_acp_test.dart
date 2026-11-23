import 'dart:convert';
import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';

import '../support/in_memory_filesystem.dart';

void main() {
  late Directory tmp;
  late SessionRepository repo;
  late String workspaceId;
  late InMemoryFilesystem fs;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('fs_session_repo_acp_');
    fs = InMemoryFilesystem();
    repo = SessionRepository(
      rootDir: tmp.path,
      storage: fakeHomeStorage(filesystem: fs),
    );
    final ws = await repo.createWorkspace([
      WorkspaceFolder(path: '/repo/main'),
    ]);
    workspaceId = ws.workspaceId;
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('personal Claude acp true persists true', () async {
    final session = (await repo.createSession(
      workspaceId,
      cli: const AgentId('claude'),
      acp: true,
    )).session;
    expect(session.acp, isTrue);
  });

  test('personal Claude acp true persists ask permission', () async {
    final session = (await repo.createSession(
      workspaceId,
      cli: const AgentId('claude'),
      acp: true,
      acpPermission: LaunchSecurityPolicy.ask,
    )).session;
    expect(session.acpPermission, LaunchSecurityPolicy.ask);

    final loaded = await repo.loadSessionsForWorkspace(workspaceId);
    final reloaded = loaded.singleWhere(
      (s) => s.sessionId == session.sessionId,
    );
    expect(reloaded.acpPermission, LaunchSecurityPolicy.ask);
  });

  test('personal Claude default persists false', () async {
    final session = (await repo.createSession(
      workspaceId,
      cli: const AgentId('claude'),
    )).session;
    expect(session.acp, isFalse);
  });

  test(
    'session.json records acp explicitly so the mode is never inferred',
    () async {
      Map<String, dynamic> sessionJson(String sessionId) {
        final key = fs.files.keys.singleWhere(
          (k) => k.endsWith('/sessions/$sessionId/session.json'),
        );
        return jsonDecode(fs.files[key]!) as Map<String, dynamic>;
      }

      final pty = (await repo.createSession(
        workspaceId,
        cli: const AgentId('claude'),
      )).session;
      final ptyRaw = sessionJson(pty.sessionId);
      expect(ptyRaw.containsKey('acp'), isTrue);
      expect(ptyRaw['acp'], isFalse);
      expect(ptyRaw.containsKey('acpPermission'), isFalse);

      final acp = (await repo.createSession(
        workspaceId,
        cli: const AgentId('claude'),
        acp: true,
      )).session;
      expect(sessionJson(acp.sessionId)['acp'], isTrue);

      final mixed = (await repo.createSession(
        workspaceId,
        sessionTeam: 'team-explicit-acp',
        rosterMembers: const [TeamMemberConfig(id: 'lead', name: 'Lead')],
        memberClis: {'lead': const AgentId('claude')},
        seedClaudeMemberAcp: false,
      )).session;
      final mixedRaw = sessionJson(mixed.sessionId);
      expect(mixedRaw['acp'], isFalse);
      final binding = (mixedRaw['members'] as List)
          .cast<Map<String, dynamic>>()
          .single;
      expect(binding.containsKey('acp'), isTrue);
      expect(binding['acp'], isFalse);
    },
  );

  test('personal Claude acp false persists fullAccess permission', () async {
    final session = (await repo.createSession(
      workspaceId,
      cli: const AgentId('claude'),
      acp: false,
      acpPermission: LaunchSecurityPolicy.ask,
    )).session;
    expect(session.acp, isFalse);
    expect(session.acpPermission, LaunchSecurityPolicy.fullAccess);
  });

  test('personal Gemini persists true even when acp is false', () async {
    final session = (await repo.createSession(
      workspaceId,
      cli: const AgentId('gemini'),
      acp: false,
    )).session;
    expect(session.acp, isTrue);
  });

  test('personal CodeBuddy persists true even when acp is false', () async {
    final session = (await repo.createSession(
      workspaceId,
      cli: const AgentId('codebuddy'),
      acp: false,
    )).session;
    expect(session.acp, isTrue);
  });

  test('ACP-only CLI stays false on WSL', () async {
    final wsl = await repo.createWorkspace([
      const WorkspaceFolder(path: '/repo/main', targetId: 'wsl:Ubuntu'),
    ]);
    final session = (await repo.createSession(
      wsl.workspaceId,
      cli: const AgentId('gemini'),
      acp: false,
    )).session;
    expect(session.acp, isFalse);
  });

  test('Antigravity ACP persists true on SSH', () async {
    final remote = await repo.createWorkspace([
      const WorkspaceFolder(path: '/repo/main', targetId: 'ssh:box'),
    ]);
    final session = (await repo.createSession(
      remote.workspaceId,
      cli: const AgentId('antigravity'),
      acp: false,
    )).session;
    expect(session.acp, isTrue);
  });

  test('uses the working directory target, not the first folder', () async {
    final mixed = await repo.createWorkspace([
      const WorkspaceFolder(path: '/wsl', targetId: 'wsl:Ubuntu'),
      const WorkspaceFolder(path: '/remote', targetId: 'ssh:box'),
    ]);
    final session = (await repo.createSession(
      mixed.workspaceId,
      cli: const AgentId('claude'),
      workingDirectory: '/remote',
      acp: true,
    )).session;
    expect(session.acp, isTrue);
    expect(session.folders.first.targetId, 'ssh:box');
  });

  test('personal Gemini acp false + acpPermission ask persists ask', () async {
    final session = (await repo.createSession(
      workspaceId,
      cli: const AgentId('gemini'),
      acp: false,
      acpPermission: LaunchSecurityPolicy.ask,
    )).session;
    expect(session.acp, isTrue);
    expect(session.acpPermission, LaunchSecurityPolicy.ask);

    final loaded = await repo.loadSessionsForWorkspace(workspaceId);
    final reloaded = loaded.singleWhere(
      (s) => s.sessionId == session.sessionId,
    );
    expect(reloaded.acp, isTrue);
    expect(reloaded.acpPermission, LaunchSecurityPolicy.ask);
  });

  test('team session persists false even when acp is true', () async {
    final session = (await repo.createSession(
      workspaceId,
      sessionTeam: 'team-1',
      rosterMembers: const [TeamMemberConfig(id: 'team-lead', name: 'Lead')],
      memberClis: {'team-lead': const AgentId('claude')},
      cli: const AgentId('gemini'),
      acp: true,
      members: [
        SessionMemberBinding(
          rosterMemberId: 'team-lead',
          taskId: 'task-lead',
          cli: AgentId('claude'),
          acp: true,
        ),
      ],
    )).session;
    expect(session.acp, isFalse);
    expect(session.members.first.acp, isTrue);
  });

  test(
    'mixed local Gemini plan path persists binding acp and keeps session acp false',
    () async {
      final created = await repo.createSession(
        workspaceId,
        sessionTeam: 'team-1',
        rosterMembers: const [TeamMemberConfig(id: 'gem', name: 'Gem')],
        memberClis: {'gem': const AgentId('gemini')},
      );
      final loaded = await repo.loadSessionsForWorkspace(workspaceId);
      final session = loaded.singleWhere(
        (s) => s.sessionId == created.session.sessionId,
      );
      expect(session.acp, isFalse);
      expect(session.members.single.cli, const AgentId('gemini'));
      expect(session.members.single.acp, isTrue);
    },
  );

  test('mixed local Claude plan path follows seedClaudeMemberAcp', () async {
    final on = (await repo.createSession(
      workspaceId,
      sessionTeam: 'team-claude-on',
      rosterMembers: const [TeamMemberConfig(id: 'lead', name: 'Lead')],
      memberClis: {'lead': const AgentId('claude')},
    )).session;
    expect(on.acp, isFalse);
    expect(on.members.single.acp, isTrue);

    final off = (await repo.createSession(
      workspaceId,
      sessionTeam: 'team-claude-off',
      rosterMembers: const [TeamMemberConfig(id: 'lead', name: 'Lead')],
      memberClis: {'lead': const AgentId('claude')},
      seedClaudeMemberAcp: false,
    )).session;
    expect(off.members.single.acp, isFalse);
  });

  test('mixed local Codex plan path follows seedCodexMemberAcp', () async {
    final on = (await repo.createSession(
      workspaceId,
      sessionTeam: 'team-codex-on',
      rosterMembers: const [TeamMemberConfig(id: 'lead', name: 'Lead')],
      memberClis: {'lead': const AgentId('codex')},
    )).session;
    expect(on.acp, isFalse);
    expect(on.members.single.acp, isTrue);

    final off = (await repo.createSession(
      workspaceId,
      sessionTeam: 'team-codex-off',
      rosterMembers: const [TeamMemberConfig(id: 'lead', name: 'Lead')],
      memberClis: {'lead': const AgentId('codex')},
      seedCodexMemberAcp: false,
    )).session;
    expect(off.members.single.acp, isFalse);
  });

  test(
    'mixed local Claude plan path stamps binding ask and keeps session fullAccess',
    () async {
      final created = await repo.createSession(
        workspaceId,
        sessionTeam: 'team-claude-ask',
        rosterMembers: const [TeamMemberConfig(id: 'lead', name: 'Lead')],
        memberClis: {'lead': const AgentId('claude')},
        acpPermission: LaunchSecurityPolicy.ask,
      );
      expect(created.session.acp, isFalse);
      expect(created.session.acpPermission, LaunchSecurityPolicy.fullAccess);
      expect(created.session.members.single.acp, isTrue);
      expect(
        created.session.members.single.acpPermission,
        LaunchSecurityPolicy.ask,
      );

      final loaded = await repo.loadSessionsForWorkspace(workspaceId);
      final session = loaded.singleWhere(
        (s) => s.sessionId == created.session.sessionId,
      );
      expect(session.acp, isFalse);
      expect(session.acpPermission, LaunchSecurityPolicy.fullAccess);
      expect(session.members.single.acpPermission, LaunchSecurityPolicy.ask);
    },
  );

  test('native Gemini plan path binds acp true for the ACP-only CLI', () async {
    final session = (await repo.createSession(
      workspaceId,
      sessionTeam: 'team-1',
      rosterMembers: const [TeamMemberConfig(id: 'gem', name: 'Gem')],
      memberClis: {'gem': const AgentId('gemini')},
    )).session;
    expect(session.acp, isFalse);
    expect(session.members.single.acp, isTrue);
  });
}
