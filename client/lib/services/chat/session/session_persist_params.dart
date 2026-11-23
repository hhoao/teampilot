import 'package:teampilot_common/agent_id.dart';
import '../../../models/app_session.dart';
import '../../../models/simple_launch_identity.dart';
import '../../../models/session_continue_overrides.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Disk-write parameters for a session that is already surfaced in the UI.
class SessionPersistParams {
  const SessionPersistParams({
    required this.sessionTeamId,
    this.purpose = SessionPurpose.normal,
    this.workflowId = '',
    this.rosterMembers = const [],
    this.cli,
    this.simpleIdentity,
    this.workingDirectory,
    this.expertKey,
    this.continueOverrides,
    this.acp = false,
    this.acpPermission = LaunchSecurityPolicy.fullAccess,
  });

  final String sessionTeamId;

  /// Durable role of the new session (builder sessions use teamGeneration).
  final SessionPurpose purpose;

  /// Team-generation workflow id when [purpose] is teamGeneration.
  final String workflowId;
  final List<TeamMemberConfig> rosterMembers;
  final AgentIdentityRef? cli;

  /// Simple launch: denormalized identity written to [AppSession].
  final SimpleLaunchIdentity? simpleIdentity;
  final String? workingDirectory;
  final String? expertKey;
  final SessionContinueOverrides? continueOverrides;

  /// Requested ACP chat runtime; resolved against team/Gemini rules on persist.
  final bool acp;

  /// ACP compose permission seed for personal sessions and mixed ACP seats.
  final LaunchSecurityPolicy acpPermission;
}
