import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/chat/conversation/history/session_history_context_builder.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/services/usage/team_pilot_usage_scan_target_provider.dart';

import '../../support/in_memory_filesystem.dart';

InMemoryFilesystem _fs() =>
    InMemoryFilesystem(pathContext: p.Context(style: p.Style.posix));

void main() {
  test('simple session becomes one target', () async {
    final storage = fakeHomeStorage(filesystem: _fs());
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      folders: const [WorkspaceFolder(path: '/home/me/proj')],
      cli: AgentId('claude'),
      createdAt: 1,
    );
    final provider = TeamPilotUsageScanTargetProvider(
      builder: SessionHistoryContextBuilder(registry: AgentCatalog.instance),
      storage: storage,
      loadSessions: () async => [session],
      loadTeams: () async => const [],
    );

    final targets = await provider.targets();

    expect(targets, hasLength(1));
    expect(targets.single.cli, const AgentId('claude'));
    expect(targets.single.sessionId, 's1');
    expect(targets.single.memberId, '');
    expect(targets.single.taskId, 's1');
    expect(targets.single.transcriptRoots, isNotEmpty);
  });

  test('mixed team expands bindings with member CLI and task id', () async {
    final storage = fakeHomeStorage(filesystem: _fs());
    const team = TeamProfile(
      id: 'team1',
      name: 'Team 1',
      members: [
        TeamMemberConfig(id: 'dev', name: 'Dev', cli: AgentId('codex')),
      ],
    );
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      sessionTeam: 'team1',
      cli: AgentId('claude'),
      folders: const [WorkspaceFolder(path: '/home/me/proj')],
      members: [
        SessionMemberBinding(
          rosterMemberId: 'dev',
          taskId: 'task-dev',
          cli: AgentId('codex'),
        ),
      ],
      createdAt: 1,
    );
    final provider = TeamPilotUsageScanTargetProvider(
      builder: SessionHistoryContextBuilder(registry: AgentCatalog.instance),
      storage: storage,
      loadSessions: () async => [session],
      loadTeams: () async => [team],
    );

    final targets = await provider.targets();

    expect(targets, hasLength(1));
    expect(targets.single.cli, const AgentId('codex'));
    expect(targets.single.memberId, 'dev');
    expect(targets.single.teamId, 'team1');
    expect(targets.single.taskId, 'task-dev');
  });

  test('native team without bindings uses session cli', () async {
    final storage = fakeHomeStorage(filesystem: _fs());
    const team = TeamProfile(id: 'team1', name: 'Team 1');
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      sessionTeam: 'team1',
      cli: AgentId('claude'),
      folders: const [WorkspaceFolder(path: '/home/me/proj')],
      createdAt: 1,
    );
    final provider = TeamPilotUsageScanTargetProvider(
      builder: SessionHistoryContextBuilder(registry: AgentCatalog.instance),
      storage: storage,
      loadSessions: () async => [session],
      loadTeams: () async => [team],
    );

    final targets = await provider.targets();

    expect(targets, hasLength(1));
    expect(targets.single.cli, const AgentId('claude'));
    expect(targets.single.memberId, '');
  });

  test('incremental mode skips sessions older than the cutoff', () async {
    final storage = fakeHomeStorage(filesystem: _fs());
    final old = AppSession(
      sessionId: 'old',
      workspaceId: 'w1',
      folders: const [WorkspaceFolder(path: '/home/me/proj')],
      cli: AgentId('claude'),
      createdAt: 100,
      updatedAt: 200,
    );
    final recent = AppSession(
      sessionId: 'recent',
      workspaceId: 'w1',
      folders: const [WorkspaceFolder(path: '/home/me/proj')],
      cli: AgentId('claude'),
      createdAt: 100,
      updatedAt: 900,
    );
    final provider = TeamPilotUsageScanTargetProvider(
      builder: SessionHistoryContextBuilder(registry: AgentCatalog.instance),
      storage: storage,
      loadSessions: () async => [old, recent],
      loadTeams: () async => const [],
      scanAll: false,
      sinceMs: 500,
    );

    final targets = await provider.targets();

    expect(targets, hasLength(1));
    expect(targets.single.sessionId, 'recent');
  });
}
