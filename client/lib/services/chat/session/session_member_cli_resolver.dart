import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/agent_identity.dart';

import '../../../models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../models/team_config.dart';

/// Resolves the effective [AgentIdentityRef] for a session member's terminal behavior.
///
/// Personal sessions (no team) use the pinned [AppSession.cli]. Team sessions
/// prefer [SessionMemberBinding.cli] when set, else [cliForMember] (live
/// profile — legacy sessions without a lock).
abstract final class SessionMemberCliResolver {
  SessionMemberCliResolver._();

  static AgentIdentityRef resolve({
    required AppSession? persistedSession,
    required TeamProfile? team,
    required String memberId,
    required AgentIdentityRef Function(
      TeamProfile team,
      String memberId, {
      List<CliPreset> globalPresets,
    })
    cliForMember,
    List<CliPreset> globalPresets = const [],
  }) {
    final isPersonal =
        persistedSession == null || persistedSession.sessionTeam.trim().isEmpty;
    if (isPersonal) {
      return persistedSession?.cli ?? kDefaultAgentId;
    }
    if (team == null) return kDefaultAgentId;
    final locked = persistedSession.bindingFor(memberId)?.cli;
    if (locked != null) return locked;
    return cliForMember(team, memberId, globalPresets: globalPresets);
  }
}
