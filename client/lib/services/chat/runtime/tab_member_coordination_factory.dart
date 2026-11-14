import 'package:teampilot/models/agent_identity.dart';
import '../../../models/cli_preset.dart';
import '../../../models/team_config.dart';
import '../session/session_working_resolver.dart';
import '../../terminal/terminal_session.dart';
import '../session/chat_tab_store.dart';
import '../session/chat_tab.dart';

/// Resolves [MemberCoordination] for a connected tab member.
final class TabMemberCoordinationFactory {
  TabMemberCoordinationFactory({
    required ChatTabStore tabStore,
    required List<CliPreset> Function() globalPresets,
    required TeamProfile? Function() activeTeam,
    SessionWorkingResolver? sessionWorking,
  }) : _tabStore = tabStore,
       _globalPresets = globalPresets,
       _activeTeam = activeTeam,
       _sessionWorking = sessionWorking ?? SessionWorkingResolver();

  final ChatTabStore _tabStore;
  final List<CliPreset> Function() _globalPresets;
  final TeamProfile? Function() _activeTeam;
  final SessionWorkingResolver _sessionWorking;

  SessionWorkingResolver get sessionWorking => _sessionWorking;

  /// Ends the seat turn the same way idle-watch does (`coordination.endTurn()`).
  void endTurnForMember(String sessionId, String memberId) {
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    if (tab == null) return;
    final shell = tab.memberShells[memberId];
    if (shell == null) return;
    final isPersonal = _sessionWorking.isPersonalTab(tab);
    forTabMember(
      tab: tab,
      memberId: memberId,
      shell: shell,
      isPersonal: isPersonal,
    ).endTurn();
  }

  MemberCoordination? forMember(
    String sessionId,
    String memberId, {
    bool directToPty = false,
  }) {
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    if (tab == null) return null;
    final shell = tab.memberShells[memberId];
    if (shell == null || !shell.isConnected) return null;

    final isPersonal = _sessionWorking.isPersonalTab(tab);
    final team = _activeTeam();
    if (!isPersonal && team == null && !directToPty) return null;

    final member = _resolveMember(tab, memberId, team, isPersonal);
    if (!member.isValid && !isPersonal && !directToPty) return null;

    final resolvedTeam = team ?? _fallbackTeam(tab, isPersonal);
    return MemberCoordination.resolve(
      shell: shell,
      member: member.isValid
          ? member
          : TeamMemberConfig(id: memberId, name: memberId),
      team: resolvedTeam,
      teamMode: resolvedTeam.teamMode,
      globalPresets: _globalPresets(),
      bus: tab.teamBus,
      session: tab.persistedSession,
      isPersonalSession: isPersonal,
    );
  }

  MemberCoordination forTabMember({
    required ChatTab tab,
    required String memberId,
    required TerminalSession shell,
    required bool isPersonal,
  }) {
    final team = _activeTeam();
    final resolvedTeam = team ?? _fallbackTeam(tab, isPersonal);
    return MemberCoordination.resolve(
      shell: shell,
      member: _resolveMember(tab, memberId, team, isPersonal),
      team: resolvedTeam,
      teamMode: resolvedTeam.teamMode,
      globalPresets: _globalPresets(),
      bus: tab.teamBus,
      session: tab.persistedSession,
      isPersonalSession: isPersonal,
    );
  }

  TeamMemberConfig resolveMember(
    ChatTab tab,
    String memberId,
    TeamProfile? team,
    bool isPersonal,
  ) => _resolveMember(tab, memberId, team, isPersonal);

  TeamProfile fallbackTeam(ChatTab tab, bool isPersonal) =>
      _fallbackTeam(tab, isPersonal);

  TeamMemberConfig _resolveMember(
    ChatTab tab,
    String memberId,
    TeamProfile? team,
    bool isPersonal,
  ) {
    if (isPersonal) {
      return TeamMemberConfig(id: memberId, name: memberId);
    }
    return team?.members.firstWhere(
          (m) => m.id == memberId,
          orElse: () => const TeamMemberConfig(id: '', name: ''),
        ) ??
        const TeamMemberConfig(id: '', name: '');
  }

  TeamProfile _fallbackTeam(ChatTab tab, bool isPersonal) {
    final session = tab.persistedSession;
    if (isPersonal) {
      return TeamProfile(
        id: '',
        name: '',
        cli: legacyCliOf(session?.cli ?? kDefaultCli.agentId),
      );
    }
    return TeamProfile(
      id: session?.sessionTeam.trim() ?? '',
      name: '',
      cli: legacyCliOf(session?.cli ?? kDefaultCli.agentId),
      teamMode: tab.teamBus != null ? TeamMode.mixed : TeamMode.native,
    );
  }
}
