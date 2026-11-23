import 'package:collection/collection.dart';

import '../../../models/app_session.dart';
import '../../../models/member_instance.dart';
import '../../../models/team_config.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../session/session_connect_request.dart';

/// Whether Chat→Terminal should auto-connect a stopped session.
///
/// After a launch / process failure, [launchError] is set and Retry is
/// explicit — revealing Terminal must only show scrollback + the banner,
/// not restart the session.
bool shouldConnectStoppedSessionOnTerminalReveal({
  required bool isRunning,
  required String? launchError,
}) {
  if (isRunning) return false;
  return (launchError ?? '').trim().isEmpty;
}

/// Rebuilds an [ExistingSessionConnect] for [session], resolving the member
/// (for team sessions) the same way [SessionWorkbenchViewToggle] does:
/// selected member id, else team-lead, else first roster member.
///
/// Returns `null` when [session] belongs to a team but [team] is unavailable.
ExistingSessionConnect? buildRetryExistingSessionConnect({
  required AppSession session,
  required String selectedMemberId,
  TeamProfile? team,
  bool preserveWorkbenchView = true,
}) {
  final isPersonal = session.sessionTeam.trim().isEmpty;
  if (isPersonal) {
    return ExistingSessionConnect(
      session: session,
      preserveWorkbenchView: preserveWorkbenchView,
    );
  }
  if (team == null) return null;

  final roster = session.members.isNotEmpty
      ? sessionRosterMembers(session, team)
      : runtimeRosterMembers(team);
  TeamMemberConfig? member;
  final mid = selectedMemberId.trim();
  if (mid.isNotEmpty) {
    member = roster.where((m) => m.id == mid).firstOrNull;
  }
  member ??= roster.where(TeamMemberNaming.isTeamLead).firstOrNull;
  member ??= roster.firstOrNull;

  return ExistingSessionConnect(
    session: session,
    team: team,
    member: member,
    preserveWorkbenchView: preserveWorkbenchView,
  );
}
