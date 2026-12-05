import '../launch/session/launch_acp_policy.dart';
import 'package:teampilot_common/agent_id.dart';
import '../../../models/app_session.dart';
import '../../../models/simple_launch_identity.dart';
import '../../../models/session_continue_overrides.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../models/workspace.dart';
import '../../../repositories/session_repository.dart';

/// User intent to create a new conversation and surface it immediately.
class SessionCreateRequest {
  const SessionCreateRequest({
    required this.workspace,
    required this.isPersonal,
    this.purpose = SessionPurpose.normal,
    this.workflowId = '',
    this.team,
    this.member,
    this.repo,
    this.cli,
    this.simpleIdentity,
    this.workingDirectory,
    this.emptyDisplayTitleFallback = 'New Chat',
    this.initialDisplayTitle = '',
    this.fixedSessionId,
    this.expertKey,
    this.continueOverrides,
    this.preserveWorkbenchView = false,
    this.acp = false,
    this.memberAcpSeed = alwaysAcpMemberSeed,
    this.acpPermission = LaunchSecurityPolicy.fullAccess,
    this.scheduleConnect = true,
  });

  final Workspace workspace;

  /// True for Simple (unteamed) launch — empty [sessionTeam].
  final bool isPersonal;

  /// Durable role of the new session (builder sessions use teamGeneration).
  final SessionPurpose purpose;

  /// Team-generation workflow id when [purpose] is teamGeneration.
  final String workflowId;

  final TeamProfile? team;
  final TeamMemberConfig? member;
  final SessionRepository? repo;
  final AgentId? cli;

  /// Simple launch: resolved identity (cli/provider/model/effort/expert/preset).
  final SimpleLaunchIdentity? simpleIdentity;
  final String? workingDirectory;

  /// UI placeholder shown while [initialDisplayTitle] and the stored display
  /// are both empty. Never persisted: a staged display from this value would
  /// block first-prompt auto-naming.
  final String emptyDisplayTitleFallback;

  /// App-owned title to seed onto the staged session (e.g. a generated team's
  /// name). Operator sessions leave this empty so the first prompt names them.
  final String initialDisplayTitle;

  /// When set, the staged session uses this id instead of a fresh UUID.
  final String? fixedSessionId;

  /// Simple summon: catalog expert key (also on [simpleIdentity.expertKey]).
  final String? expertKey;

  /// Session-level continue overrides (e.g. landing permission chip).
  final SessionContinueOverrides? continueOverrides;

  /// When true, keep the new tab on Chat instead of forcing Terminal on connect.
  final bool preserveWorkbenchView;

  /// Personal ACP chat runtime preference; ignored for teams.
  final bool acp;

  /// Per-CLI ACP preference used when stamping a mixed team's members.
  final MemberAcpSeed memberAcpSeed;

  /// ACP compose permission seed for personal sessions and mixed ACP seats.
  final LaunchSecurityPolicy acpPermission;

  /// When false, stage the tab and skip the connect job. The caller enqueues
  /// that same create connect later. Ordinary creates leave this true.
  final bool scheduleConnect;
}
