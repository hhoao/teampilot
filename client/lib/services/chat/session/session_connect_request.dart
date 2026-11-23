import 'package:teampilot_common/agent_id.dart';

import '../../../models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../models/workspace.dart';

/// Target for [SessionLaunchService.connectWorkspaceSession].
sealed class SessionConnectRequest {}

/// Connect the active team workspace session (materialize when tabs are empty).
final class TeamSessionConnect extends SessionConnectRequest {
  TeamSessionConnect(this.team);

  final TeamProfile team;
}

/// Connect the active Simple (unteamed) workspace session.
final class PersonalSessionConnect extends SessionConnectRequest {
  PersonalSessionConnect({required this.workspaceId, this.cliOverride});

  final String workspaceId;
  final AgentIdentityRef? cliOverride;
}

/// Connect an already-open review tab for a specific persisted session.
///
/// Used by session history review submit — must resume [session], not
/// materialize a new workspace default or pick another personal session.
final class ExistingSessionConnect extends SessionConnectRequest {
  ExistingSessionConnect({
    required this.session,
    this.team,
    this.member,
    this.workspace,
    this.preserveWorkbenchView = false,
  });

  final AppSession session;
  final TeamProfile? team;
  final TeamMemberConfig? member;
  final Workspace? workspace;

  /// When true, connect without forcing the tab onto Terminal (Chat continue).
  final bool preserveWorkbenchView;
}
