import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/services/chat/session/chat_tab_info.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/member_presence.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/chat/session/session_working_resolver.dart';
import 'package:teampilot/services/chat/team_bus/team_bus.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';

import '../chat/team_bus/support/fake_member_launcher.dart';
import '../../support/in_memory_filesystem.dart';

void main() {
  final resolver = SessionWorkingResolver();

  group('SessionWorkingResolver.isMemberWorking', () {
    test('presence snapshot true for working member, false for idle peer', () {
      final tab =
          ChatTab(
              info: ChatTabInfo(id: 'mixed-1', title: 'M', subtitle: ''),
              cliTeamName: 'team-a',
            )
            ..persistedSession = AppSession(
              sessionId: 'mixed-1',
              workspaceId: 'ws',
              folders: const [],
              sessionTeam: 'team-1',
              createdAt: 0,
            )
            ..teamBus = TeamBus(launcher: FakeMemberLauncher())
            ..attachShell('worker', _ConnectedShell())
            ..attachShell('idle-peer', _ConnectedShell());

      const team = TeamProfile(
        id: 'team-1',
        name: 'T',
        teamMode: TeamMode.mixed,
        cli: AgentId('cursor'),
        members: [
          TeamMemberConfig(id: 'worker', name: 'worker'),
          TeamMemberConfig(id: 'idle-peer', name: 'idle-peer'),
        ],
      );

      final presence = {
        'worker': const MemberPresence(
          connection: MemberConnection.connected,
          availability: MemberAvailability.working,
        ),
        'idle-peer': const MemberPresence(
          connection: MemberConnection.connected,
          availability: MemberAvailability.idle,
        ),
      };

      expect(
        resolver.isMemberWorking(
          tab: tab,
          memberId: 'worker',
          team: team,
          globalPresets: const [],
          presence: presence,
          usePresenceSnapshot: true,
        ),
        isTrue,
      );

      expect(
        resolver.isMemberWorking(
          tab: tab,
          memberId: 'idle-peer',
          team: team,
          globalPresets: const [],
          presence: presence,
          usePresenceSnapshot: true,
        ),
        isFalse,
      );
    });
  });
}

class _ConnectedShell extends TerminalSession {
  _ConnectedShell()
    : super(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executable: 'true',
        fs: InMemoryFilesystem(),
      );

  @override
  bool get isRunning => true;

  @override
  bool get isConnected => true;

  @override
  void dispose() {}
}
