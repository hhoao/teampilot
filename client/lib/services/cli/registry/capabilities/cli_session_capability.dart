import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:path/path.dart' as p;

import '../../../io/filesystem.dart';
import '../agent_ports/agent_catalog.dart';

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
        PostManifestFlushContext,
        SessionHookMaterializationPaths;

CliSessionCapability _sessionCapabilityFor(
  AgentIdentityRef tool, {
  AgentCapabilityCatalog? registry,
}) {
  return (registry ?? AgentCatalog.instance)
          .capability<CliSessionCapability>(tool) ??
      const DefaultCliConfigLayout();
}

/// Resolves the CONFIG_DIR for [tool] via its [CliSessionCapability],
/// falling back to [DefaultCliConfigLayout] when the CLI registers no session
/// capability.
String sessionConfigDirForTool(
  AgentIdentityRef tool,
  RuntimeLayout layout, {
  required String workspaceId,
  required String sessionId,
  String? memberId,
  String? teamId,
  AgentCapabilityCatalog? registry,
}) {
  final cap = _sessionCapabilityFor(tool, registry: registry);
  return cap.sessionConfigDir(
    layout,
    tool,
    workspaceId: workspaceId,
    sessionId: sessionId,
    memberId: memberId,
    teamId: teamId,
  );
}

/// Isolated member home root for resource/prompt/hook writers, if any.
String? sessionIsolatedHomeRootForTool(
  AgentIdentityRef tool,
  RuntimeLayout layout, {
  required String workspaceId,
  required String sessionId,
  String? memberId,
  String? teamId,
  AgentCapabilityCatalog? registry,
}) {
  final cap = _sessionCapabilityFor(tool, registry: registry);
  return cap.sessionIsolatedHomeRoot(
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
  required AgentIdentityRef tool,
  required RuntimeLayout layout,
  required String workspaceId,
  required String sessionId,
  String? memberId,
  String? teamId,
  AgentCapabilityCatalog? registry,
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
  AgentIdentityRef tool, {
  required p.Context pathContext,
  required String memberToolDir,
  String? memberHome,
  TeamMemberConfig? member,
  AgentCapabilityCatalog? registry,
}) {
  final cap = _sessionCapabilityFor(tool, registry: registry);
  return cap.hookMaterializationPaths(
    pathContext: pathContext,
    memberToolDir: memberToolDir,
    memberHome: memberHome,
    member: member,
  );
}
