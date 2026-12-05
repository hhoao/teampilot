import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:path/path.dart' as p;

import '../io/filesystem.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';

export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        CliSessionCapability,
        CliSessionFinalizeContext,
        CliSessionGateContext,
        CliSessionGateDecision,
        CliSessionInitContext,
        CliSessionInitResult,
        CliSessionPersistContext,
        CliSessionPersistResult,
        CliSessionPhase,
        DefaultCliConfigLayout,
        SessionConfigLocatorCapability,
        SessionConfigLocatorCapabilityX,
        TeamMode,
        PostManifestFlushContext,
        SessionHookMaterializationPaths;

SessionConfigLocatorCapability _sessionConfigLocatorFor(
  AgentId tool, {
  required AgentCapabilityCatalog registry,
}) {
  final locator = registry.capability<SessionConfigLocatorCapability>(tool);
  if (locator != null) return locator;
  return const DefaultCliConfigLayout();
}

/// Resolves the neutral session locator for [tool].
SessionConfigLocatorCapability sessionConfigLocatorForTool(
  AgentId tool, {
  required AgentCapabilityCatalog registry,
}) => _sessionConfigLocatorFor(tool, registry: registry);

/// Resolves the member path segment using the selected CLI's layout policy.
String? sessionMemberPathSegmentForTool(
  AgentId tool, {
  required TeamMode teamMode,
  required String memberId,
  required AgentCapabilityCatalog registry,
}) => _sessionConfigLocatorFor(
  tool,
  registry: registry,
).sessionMemberPathSegment(teamMode: teamMode, memberId: memberId);

CliSessionCapability _sessionCapabilityFor(
  AgentId tool, {
  required AgentCapabilityCatalog registry,
}) {
  return registry.capability<CliSessionCapability>(tool) ??
      const DefaultCliConfigLayout();
}

/// Resolves the CONFIG_DIR for [tool] via its [SessionConfigLocatorCapability],
/// falling back to [DefaultCliConfigLayout] for unregistered tools.
String sessionConfigDirForTool(
  AgentId tool,
  RuntimeLayout layout, {
  required String workspaceId,
  required String sessionId,
  String? memberId,
  String? teamId,
  required AgentCapabilityCatalog registry,
}) {
  final cap = _sessionConfigLocatorFor(tool, registry: registry);
  return cap.sessionConfigDir(
    layout,
    tool,
    workspaceId: workspaceId,
    sessionId: sessionId,
    memberId: memberId,
    teamId: teamId,
  );
}

/// Resolves and prepares isolated member home before Phase-A resource writes.
Future<String?> sessionMemberHomePreparedForResourceWrites({
  required Filesystem fs,
  required AgentId tool,
  required RuntimeLayout layout,
  required String workspaceId,
  required String sessionId,
  String? memberId,
  String? teamId,
  required AgentCapabilityCatalog registry,
}) async {
  final cap = _sessionCapabilityFor(tool, registry: registry);
  final root = cap.sessionIsolatedHomeRoot(
    layout,
    tool,
    workspaceId: workspaceId,
    sessionId: sessionId,
    memberId: memberId,
    teamId: teamId,
  );
  if (root == null || root.trim().isEmpty) return null;
  return cap.prepareSessionIsolatedHome(fs: fs, canonicalHome: root);
}

/// Hook materialization paths for [tool] via [CliSessionCapability].
SessionHookMaterializationPaths hookMaterializationPathsForTool(
  AgentId tool, {
  required p.Context pathContext,
  required String memberToolDir,
  String? memberHome,
  TeamMemberConfig? member,
  required AgentCapabilityCatalog registry,
}) {
  final cap = _sessionCapabilityFor(tool, registry: registry);
  return cap.hookMaterializationPaths(
    pathContext: pathContext,
    memberToolDir: memberToolDir,
    memberHome: memberHome,
    member: member,
  );
}
