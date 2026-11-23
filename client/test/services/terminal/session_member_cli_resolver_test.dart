import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/services/chat/session/session_member_cli_resolver.dart';

void main() {
  group('SessionMemberCliResolver', () {
    AgentIdentityRef cliForMember(
      TeamProfile team,
      String memberId, {
      List<CliPreset> globalPresets = const [],
    }) {
      for (final m in team.members) {
        if (m.id == memberId) return m.cli ?? team.cli;
      }
      return team.cli;
    }

    test('personal session uses pinned cli', () {
      final cli = SessionMemberCliResolver.resolve(
        persistedSession: AppSession(
          sessionId: 's1',
          workspaceId: 'w1',
          cli: AgentId('cursor'),
          createdAt: 1,
        ),
        team: null,
        memberId: 'solo',
        cliForMember: cliForMember,
      );

      expect(cli.value, const AgentId('cursor').value);
    });

    test('personal session without pinned cli falls back to claude', () {
      final cli = SessionMemberCliResolver.resolve(
        persistedSession: AppSession(
          sessionId: 's1',
          workspaceId: 'w1',
          createdAt: 1,
        ),
        team: null,
        memberId: 'solo',
        cliForMember: cliForMember,
      );

      expect(cli.value, const AgentId('claude').value);
    });

    test('team session resolves member override', () {
      final team = TeamProfile(
        id: 't1',
        name: 'Team',
        cli: AgentId('claude'),
        members: [
          TeamMemberConfig(
            id: 'worker',
            name: 'Worker',
            cli: AgentId('cursor'),
          ),
        ],
      );

      final cli = SessionMemberCliResolver.resolve(
        persistedSession: AppSession(
          sessionId: 's1',
          workspaceId: 'w1',
          sessionTeam: 't1',
          createdAt: 1,
        ),
        team: team,
        memberId: 'worker',
        cliForMember: cliForMember,
      );

      expect(cli.value, const AgentId('cursor').value);
    });

    test('team session falls back to team cli for unknown member', () {
      final team = TeamProfile(
        id: 't1',
        name: 'Team',
        cli: AgentId('codex'),
        members: const [],
      );

      final cli = SessionMemberCliResolver.resolve(
        persistedSession: AppSession(
          sessionId: 's1',
          workspaceId: 'w1',
          sessionTeam: 't1',
          createdAt: 1,
        ),
        team: team,
        memberId: 'missing',
        cliForMember: cliForMember,
      );

      expect(cli.value, const AgentId('codex').value);
    });

    test('team session prefers binding.cli over live profile', () {
      final team = TeamProfile(
        id: 't1',
        name: 'Team',
        cli: AgentId('cursor'),
        members: [
          TeamMemberConfig(
            id: 'team-lead',
            name: 'Lead',
            cli: AgentId('cursor'),
          ),
        ],
      );
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        sessionTeam: 't1',
        members: [
          SessionMemberBinding(
            rosterMemberId: 'team-lead',
            taskId: 'task',
            cli: AgentId('claude'),
          ),
        ],
        createdAt: 1,
      );

      final cli = SessionMemberCliResolver.resolve(
        persistedSession: session,
        team: team,
        memberId: 'team-lead',
        cliForMember: cliForMember,
      );

      expect(cli.value, const AgentId('claude').value);
    });

    test('team session without binding.cli uses cliForMember', () {
      final team = TeamProfile(
        id: 't1',
        name: 'Team',
        cli: AgentId('cursor'),
        members: [
          TeamMemberConfig(
            id: 'worker',
            name: 'Worker',
            cli: AgentId('opencode'),
          ),
        ],
      );
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        sessionTeam: 't1',
        members: [
          SessionMemberBinding(rosterMemberId: 'worker', taskId: 'task'),
        ],
        createdAt: 1,
      );

      final cli = SessionMemberCliResolver.resolve(
        persistedSession: session,
        team: team,
        memberId: 'worker',
        cliForMember: cliForMember,
      );

      expect(cli.value, const AgentId('opencode').value);
    });
  });
}
