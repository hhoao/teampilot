import 'package:teampilot/models/agent_identity.dart';

import 'chat_tab.dart';
import '../../../models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../models/member_instance.dart';
import '../../../models/member_presence.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../runtime/member_coordination.dart';

export '../runtime/member_coordination.dart'
    show MemberCoordination, MemberCoordinationScope;

/// Session-level working indicator — same rules as the members panel.
final class SessionWorkingResolver {
  SessionWorkingResolver({AgentExecutionCapabilities? executionCapabilities})
    : _executionCapabilities = executionCapabilities;

  final AgentExecutionCapabilities? _executionCapabilities;

  bool isPersonalTab(ChatTab tab) =>
      MemberCoordinationScope.isPersonalSession(tab: tab);

  bool usesPresenceSnapshotForTab({
    required ChatTab tab,
    required String? activeSessionId,
    required bool presenceNonEmpty,
  }) {
    if (!presenceNonEmpty || activeSessionId == null) return false;
    if (tab.sessionId != activeSessionId) return false;
    if (isPersonalTab(tab)) return false;
    // Native Claude roster + mixed bus both publish via [MemberPresenceCubit].
    return true;
  }

  bool tabHasWorkingMember({
    required ChatTab tab,
    required TeamProfile? team,
    required List<CliPreset> globalPresets,
    Map<String, bool> claudeWorkingByMemberId = const {},
  }) {
    if (tab.shells.isEmpty) return false;

    final session = tab.persistedSession;
    final members = team != null
        ? (session != null && session.members.isNotEmpty
                  ? sessionRosterMembers(session, team)
                  : runtimeRosterMembers(team))
              .where((m) => m.isValid)
        : tab.shells.keys.map((id) => TeamMemberConfig(id: id, name: id));

    for (final member in members) {
      if (isMemberWorking(
        tab: tab,
        memberId: member.id,
        team: team,
        globalPresets: globalPresets,
        claudeWorkingByMemberId: claudeWorkingByMemberId,
      )) {
        return true;
      }
    }
    return false;
  }

  bool isMemberWorking({
    required ChatTab tab,
    required String memberId,
    required TeamProfile? team,
    required List<CliPreset> globalPresets,
    Map<String, MemberPresence> presence = const {},
    bool usePresenceSnapshot = false,
    Map<String, bool> claudeWorkingByMemberId = const {},
  }) {
    if (usePresenceSnapshot) {
      return presence[memberId]?.isWorking ?? false;
    }

    final shell = tab.shells[memberId];
    if (shell == null || !shell.isConnected) return false;

    final resolvedTeam = team ?? _fallbackTeam(tab);
    final teamMode = resolvedTeam.teamMode;
    final bus = tab.teamBus;
    final isPersonal = isPersonalTab(tab);
    final session = tab.persistedSession;

    final TeamMemberConfig member;
    if (team != null) {
      final roster = session != null && session.members.isNotEmpty
          ? sessionRosterMembers(session, team)
          : runtimeRosterMembers(team);
      member = roster.firstWhere(
        (m) => m.id == memberId,
        orElse: () => const TeamMemberConfig(id: '', name: ''),
      );
      if (!member.isValid) return false;
    } else {
      member = TeamMemberConfig(id: memberId, name: memberId);
    }

    final coordination = MemberCoordination.resolve(
      shell: shell,
      member: member,
      team: resolvedTeam,
      teamMode: teamMode,
      globalPresets: globalPresets,
      bus: bus,
      session: session,
      isPersonalSession: isPersonal,
      claudeRosterWorking: claudeWorkingByMemberId[memberId] ?? false,
      executionCapabilities:
          _executionCapabilities ?? shell.executionCapabilities,
    );
    if (coordination.availability() == MemberAvailability.working) {
      return true;
    }
    return coordination.countsAsSessionWorkingWhileBooting();
  }

  TeamProfile _fallbackTeam(ChatTab tab) {
    final session = tab.persistedSession;
    final hasBus = tab.teamBus != null;
    return TeamProfile(
      id: session?.sessionTeam.trim() ?? '',
      name: '',
      cli: session?.cli ?? kDefaultAgentId,
      teamMode: hasBus ? TeamMode.mixed : TeamMode.native,
    );
  }
}
