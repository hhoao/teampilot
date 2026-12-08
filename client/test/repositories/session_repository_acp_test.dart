import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:convert';
import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot/models/acp_session_selection.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';

import '../support/in_memory_filesystem.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import '../support/member_acp_seed.dart';

void main() {
  late Directory tmp;
  late SessionRepository repo;
  late String workspaceId;
  late InMemoryFilesystem fs;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('fs_session_repo_acp_');
    fs = InMemoryFilesystem();
    repo = SessionRepository(
      registry: AgentCatalog.instance,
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
    expect(session.isAcp, isTrue);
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
    expect(session.isAcp, isFalse);
  });

  test(
    'session.json records protocol explicitly so the mode is never inferred',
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
      expect(ptyRaw.containsKey('protocol'), isTrue);
      expect(ptyRaw['protocol'], 'tui');
      expect(ptyRaw.containsKey('acpPermission'), isFalse);

      final acp = (await repo.createSession(
        workspaceId,
        cli: const AgentId('claude'),
        acp: true,
      )).session;
      expect(sessionJson(acp.sessionId)['protocol'], 'acp');

      final mixed = (await repo.createSession(
        workspaceId,
        sessionTeam: 'team-explicit-acp',
        rosterMembers: const [TeamMemberConfig(id: 'lead', name: 'Lead')],
        memberClis: {'lead': const AgentId('claude')},
        memberAcpSeed: memberAcpSeedOf({'claude': false}),
      )).session;
      final mixedRaw = sessionJson(mixed.sessionId);
      expect(mixedRaw['protocol'], 'tui');
      final binding = (mixedRaw['members'] as List)
          .cast<Map<String, dynamic>>()
          .single;
      expect(binding.containsKey('protocol'), isTrue);
      expect(binding['protocol'], 'tui');
    },
  );

  test('personal Claude acp false persists fullAccess permission', () async {
    final session = (await repo.createSession(
      workspaceId,
      cli: const AgentId('claude'),
      acp: false,
      acpPermission: LaunchSecurityPolicy.ask,
    )).session;
    expect(session.isAcp, isFalse);
    expect(session.acpPermission, LaunchSecurityPolicy.fullAccess);
  });

  test('personal Gemini persists true even when acp is false', () async {
    final session = (await repo.createSession(
      workspaceId,
      cli: const AgentId('gemini'),
      acp: false,
    )).session;
    expect(session.isAcp, isTrue);
  });

  test('personal CodeBuddy persists true even when acp is false', () async {
    final session = (await repo.createSession(
      workspaceId,
      cli: const AgentId('codebuddy'),
      acp: false,
    )).session;
    expect(session.isAcp, isTrue);
  });

  test('ACP-only CLI stays false on WSL, including on reload', () async {
    final wsl = await repo.createWorkspace([
      const WorkspaceFolder(path: '/repo/main', targetId: 'wsl:Ubuntu'),
    ]);
    final session = (await repo.createSession(
      wsl.workspaceId,
      cli: const AgentId('gemini'),
      acp: false,
    )).session;
    expect(session.isAcp, isFalse);

    // Load-boundary inference must be target-aware: a WSL target lacks ACP, so
    // this legitimately-PTY session must not be healed to ACP.
    final reloaded = (await repo.loadSessionsForWorkspace(wsl.workspaceId))
        .singleWhere((s) => s.sessionId == session.sessionId);
    expect(reloaded.isAcp, isFalse);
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
    expect(session.isAcp, isTrue);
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
    expect(session.isAcp, isTrue);
    expect(session.folders.first.targetId, 'ssh:box');
  });

  test('personal Gemini acp false + acpPermission ask persists ask', () async {
    final session = (await repo.createSession(
      workspaceId,
      cli: const AgentId('gemini'),
      acp: false,
      acpPermission: LaunchSecurityPolicy.ask,
    )).session;
    expect(session.isAcp, isTrue);
    expect(session.acpPermission, LaunchSecurityPolicy.ask);

    final loaded = await repo.loadSessionsForWorkspace(workspaceId);
    final reloaded = loaded.singleWhere(
      (s) => s.sessionId == session.sessionId,
    );
    expect(reloaded.isAcp, isTrue);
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
          protocol: AgentProtocol.acp,
        ),
      ],
    )).session;
    expect(session.isAcp, isFalse);
    expect(session.members.first.isAcp, isTrue);
  });

  test('updateAcpSelection rewrites the personal seat on disk', () async {
    final session = (await repo.createSession(
      workspaceId,
      cli: const AgentId('codebuddy'),
      acp: true,
    )).session;

    final updated = await repo.updateAcpSelection(
      session.sessionId,
      const AcpSessionSelection(
        mode: 'bypassPermissions',
        config: {'thought_level': 'high'},
      ),
    );
    expect(updated, isNotNull);

    final disk = (await repo.loadSessionsForWorkspace(workspaceId))
        .singleWhere((s) => s.sessionId == session.sessionId);
    expect(disk.acpMode, 'bypassPermissions');
    expect(disk.acpConfig, {'thought_level': 'high'});
  });

  test('updateAcpSelection rewrites one member binding', () async {
    final session = (await repo.createSession(
      workspaceId,
      sessionTeam: 'team-1',
      rosterMembers: const [
        TeamMemberConfig(id: 'lead', name: 'Lead'),
        TeamMemberConfig(id: 'pty', name: 'Pty'),
      ],
      memberClis: {
        'lead': const AgentId('codebuddy'),
        'pty': const AgentId('claude'),
      },
      members: const [
        SessionMemberBinding(
          rosterMemberId: 'lead',
          taskId: 'task-lead',
          cli: AgentId('codebuddy'),
          protocol: AgentProtocol.acp,
        ),
        SessionMemberBinding(
          rosterMemberId: 'pty',
          taskId: 'task-pty',
          cli: AgentId('claude'),
          protocol: AgentProtocol.tui,
        ),
      ],
    )).session;

    await repo.updateAcpSelection(
      session.sessionId,
      const AcpSessionSelection(
        mode: 'plan',
        config: {'thought_level': 'high'},
      ),
      memberId: 'lead',
    );

    final disk = (await repo.loadSessionsForWorkspace(workspaceId))
        .singleWhere((s) => s.sessionId == session.sessionId);
    final lead = disk.members.firstWhere((m) => m.rosterMemberId == 'lead');
    expect(lead.acpMode, 'plan');
    expect(lead.acpConfig, {'thought_level': 'high'});
    expect(disk.acpMode, isEmpty);
  });

  test('updateAcpSelection no-ops for an unknown session', () async {
    final updated = await repo.updateAcpSelection(
      'missing-session',
      const AcpSessionSelection(mode: 'plan'),
    );
    expect(updated, isNull);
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
      expect(session.isAcp, isFalse);
      expect(session.members.single.cli, const AgentId('gemini'));
      expect(session.members.single.isAcp, isTrue);
    },
  );

  test(
    'mixed local Claude plan path follows the Claude ACP preference',
    () async {
      final on = (await repo.createSession(
        workspaceId,
        sessionTeam: 'team-claude-on',
        rosterMembers: const [TeamMemberConfig(id: 'lead', name: 'Lead')],
        memberClis: {'lead': const AgentId('claude')},
      )).session;
      expect(on.isAcp, isFalse);
      expect(on.members.single.isAcp, isTrue);

      final off = (await repo.createSession(
        workspaceId,
        sessionTeam: 'team-claude-off',
        rosterMembers: const [TeamMemberConfig(id: 'lead', name: 'Lead')],
        memberClis: {'lead': const AgentId('claude')},
        memberAcpSeed: memberAcpSeedOf({'claude': false}),
      )).session;
      expect(off.members.single.isAcp, isFalse);
    },
  );

  test(
    'mixed local Codex plan path follows the Codex ACP preference',
    () async {
      final on = (await repo.createSession(
        workspaceId,
        sessionTeam: 'team-codex-on',
        rosterMembers: const [TeamMemberConfig(id: 'lead', name: 'Lead')],
        memberClis: {'lead': const AgentId('codex')},
      )).session;
      expect(on.isAcp, isFalse);
      expect(on.members.single.isAcp, isTrue);

      final off = (await repo.createSession(
        workspaceId,
        sessionTeam: 'team-codex-off',
        rosterMembers: const [TeamMemberConfig(id: 'lead', name: 'Lead')],
        memberClis: {'lead': const AgentId('codex')},
        memberAcpSeed: memberAcpSeedOf({'codex': false}),
      )).session;
      expect(off.members.single.isAcp, isFalse);
    },
  );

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
      expect(created.session.isAcp, isFalse);
      expect(created.session.acpPermission, LaunchSecurityPolicy.fullAccess);
      expect(created.session.members.single.isAcp, isTrue);
      expect(
        created.session.members.single.acpPermission,
        LaunchSecurityPolicy.ask,
      );

      final loaded = await repo.loadSessionsForWorkspace(workspaceId);
      final session = loaded.singleWhere(
        (s) => s.sessionId == created.session.sessionId,
      );
      expect(session.isAcp, isFalse);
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
    expect(session.isAcp, isFalse);
    expect(session.members.single.isAcp, isTrue);
  });

  test(
    'legacy documents resolve ACP at load: acp flag, CLI inference, healed tui',
    () async {
      String docKey(String id) => fs.files.keys.singleWhere(
        (k) => k.endsWith('/sessions/$id/session.json'),
      );
      void writeDoc(String id, Map<String, Object?> doc) {
        fs.files[docKey(id)] = jsonEncode(doc);
      }

      Future<String> seed(AgentId cli) async =>
          (await repo.createSession(workspaceId, cli: cli)).session.sessionId;

      // Pre-`protocol` docs written with the old boolean flag.
      final claudeAcp = await seed(const AgentId('claude'));
      writeDoc(claudeAcp, {
        'sessionId': claudeAcp,
        'workspaceId': workspaceId,
        'cli': 'claude',
        'acp': true,
        'createdAt': 1,
      });

      // Oldest docs (no acp/protocol) for an ACP-only CLI -> inferred at load.
      final geminiNone = await seed(const AgentId('gemini'));
      writeDoc(geminiNone, {
        'sessionId': geminiNone,
        'workspaceId': workspaceId,
        'cli': 'gemini',
        'createdAt': 2,
      });

      // A pre-fix build rewrote an ACP-only session as tui -> healed at load.
      final codebuddyTui = await seed(const AgentId('codebuddy'));
      writeDoc(codebuddyTui, {
        'sessionId': codebuddyTui,
        'workspaceId': workspaceId,
        'cli': 'codebuddy',
        'protocol': 'tui',
        'createdAt': 3,
      });

      // Optional CLI with neither key stays PTY (no false positive).
      final claudeNone = await seed(const AgentId('claude'));
      writeDoc(claudeNone, {
        'sessionId': claudeNone,
        'workspaceId': workspaceId,
        'cli': 'claude',
        'createdAt': 4,
      });

      final loaded = {
        for (final s in await repo.loadSessionsForWorkspace(workspaceId))
          s.sessionId: s.isAcp,
      };
      expect(loaded[claudeAcp], isTrue, reason: 'legacy acp flag honored');
      expect(loaded[geminiNone], isTrue, reason: 'ACP-only CLI inferred');
      expect(loaded[codebuddyTui], isTrue, reason: 'corrupted tui healed');
      expect(loaded[claudeNone], isFalse, reason: 'optional CLI stays PTY');
    },
  );
}
