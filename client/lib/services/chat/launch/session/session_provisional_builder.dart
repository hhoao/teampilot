import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'package:teampilot_common/agent_id.dart';

import '../../../../models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../../models/simple_launch_identity.dart';
import '../../../../models/workspace.dart';
import '../../../../models/workspace_folder.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../../../storage/work_target_canonicalizer.dart';
import 'launch_acp_policy.dart';

/// In-memory session used to stage the workbench before disk persistence.
AppSession buildProvisionalSession({
  required AgentExecutionCapabilities executionCapabilities,
  required String sessionId,
  required Workspace workspace,
  required bool isPersonal,
  required bool usesPosixPaths,
  AgentId? cli,
  SimpleLaunchIdentity? simpleIdentity,
  String? workingDirectory,
  String sessionTeamId = '',
  String? expertKey,
  RuntimeTarget? home,
  SessionPurpose purpose = SessionPurpose.normal,
  String workflowId = '',
  bool? acp,
  AgentCapabilityCatalog? registry,
}) {
  final effectiveRegistry = registry;
  final now = DateTime.now().millisecondsSinceEpoch;
  final trimmedTeam = sessionTeamId.trim();
  final folders = Workspace.foldersForPrimaryPath(
    workspace.folders,
    workingDirectory ?? '',
    usesPosixPaths: usesPosixPaths,
    defaultTargetId: home == null
        ? null
        : WorkTargetCanonicalizer.defaultFolderTargetId(home),
  );
  final identity = isPersonal
      ? (simpleIdentity ??
            SimpleLaunchIdentity.resolve(
              cli: cli,
              expertKey: expertKey,
              officialProviderId: effectiveRegistry?.defaultOfficialProviderId,
            ))
      : null;

  // Personal-only by contract: team ACP lives on the member seats
  // (`isAcpChatSeat`), never on the session, so a team session is always
  // `acp: false` even when the caller requests it.
  final launchCli = identity == null ? cli : identity.cli;
  final targetId = folders.isEmpty
      ? WorkspaceFolder.localTargetId
      : folders.first.targetId;
  final resolvedAcp =
      trimmedTeam.isEmpty &&
      isPersonal &&
      resolveAcpOnTarget(
        executionCapabilities: executionCapabilities,
        cli: launchCli,
        targetId: targetId,
        requested: acp ?? false,
      );

  return AppSession(
    sessionId: sessionId,
    workspaceId: workspace.workspaceId,
    folders: folders,
    display: '',
    sessionTeam: trimmedTeam,
    profileId: '',
    cliTeamName: '',
    cli: isPersonal ? (identity?.cli ?? cli) : null,
    provider: identity?.provider ?? '',
    model: identity?.model ?? '',
    effort: identity?.effort ?? '',
    acpMode: identity?.acpMode ?? '',
    acpConfig: identity?.acpConfig ?? const {},
    presetId: identity?.presetId ?? '',
    members: const [],
    memberTargets: const {},
    launchState: AppSessionLaunchState.created,
    createdAt: now,
    updatedAt: now,
    expertKey: identity?.expertKey.isNotEmpty == true
        ? identity!.expertKey
        : (expertKey?.trim() ?? ''),
    purpose: purpose,
    workflowId: workflowId,
    protocol: resolvedAcp ? AgentProtocol.acp : AgentProtocol.tui,
  );
}
