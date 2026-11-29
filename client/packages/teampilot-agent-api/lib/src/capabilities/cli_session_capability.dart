import 'package:teampilot_common/agent_id.dart';
import 'package:path/path.dart' as p;

import '../agent_capability.dart';
import '../agent_ports.dart';
import '../launch/session_home_paths.dart';
import '../launch/work_plane_script_runner.dart';
import '../mcp/member_bus_idle_endpoint.dart';
import '../models/team_config.dart';
import '../models/member_path_codec.dart';
import 'session_config_locator_capability.dart';
import '../prompt/workspace_base_info_inputs.dart';
import '../storage/runtime_layout.dart';

/// On-disk hook writer targets for launch-time resource provision.
typedef SessionHookMaterializationPaths = ({
  String hooksDir,
  String? configPath,
});

/// Phased initialization for a CLI session on the work plane.
enum CliSessionPhase { persisted, auth, config, overlay, ready, degraded }

class CliSessionGateDecision {
  const CliSessionGateDecision({required this.allowed, this.reason});

  final bool allowed;
  final String? reason;
}

class CliSessionPersistContext {
  const CliSessionPersistContext({
    required this.workspaceId,
    required this.sessionId,
    required this.tool,
    required this.paths,
    this.memberId,
    this.team,
    this.busIdle,
    this.workingDirectory = '',
    this.additionalDirectories = const [],
    this.crossMachine = false,
  });

  final String workspaceId;
  final String sessionId;
  final String? memberId;
  final AgentId tool;
  final SessionHomePaths paths;
  final TeamProfile? team;
  final MemberBusIdleEndpoint? busIdle;
  final String workingDirectory;
  final List<String> additionalDirectories;
  final bool crossMachine;
}

class CliSessionInitContext {
  const CliSessionInitContext({
    required this.workspaceId,
    required this.sessionId,
    required this.memberId,
    required this.tool,
    required this.paths,
    this.team,
    this.busIdle,
    this.workingDirectory = '',
    this.additionalDirectories = const [],
    this.workspaceBaseInfo = WorkspaceBaseInfoPromptInputs.empty,
    this.crossMachine = false,
    this.resolvedProviderId,
    this.credentialBasePath,
  });

  final String workspaceId;
  final String sessionId;
  final String memberId;
  final AgentId tool;
  final SessionHomePaths paths;
  final TeamProfile? team;
  final MemberBusIdleEndpoint? busIdle;
  final String workingDirectory;
  final List<String> additionalDirectories;
  final WorkspaceBaseInfoPromptInputs workspaceBaseInfo;
  final bool crossMachine;

  /// Launch-resolved Cursor provider id (preset / member / team), when known.
  final String? resolvedProviderId;

  /// Control-plane teampilot root for provider credential reads (defaults to
  /// [paths.basePath] when omitted).
  final String? credentialBasePath;
}

class CliSessionGateContext {
  const CliSessionGateContext({
    required this.workspaceId,
    required this.sessionId,
    required this.memberId,
    required this.tool,
    this.paths,
    this.team,
    this.busIdle,
    this.workingDirectory = '',
    this.crossMachine = false,
  });

  final String workspaceId;
  final String sessionId;
  final String memberId;
  final AgentId tool;
  final SessionHomePaths? paths;
  final TeamProfile? team;
  final MemberBusIdleEndpoint? busIdle;
  final String workingDirectory;
  final bool crossMachine;
}

class CliSessionFinalizeContext {
  const CliSessionFinalizeContext({
    required this.workspaceId,
    required this.sessionId,
    required this.tool,
    required this.paths,
    this.memberId,
    this.team,
    this.busIdle,
    this.workingDirectory = '',
    this.crossMachine = false,
  });

  final String workspaceId;
  final String sessionId;
  final String? memberId;
  final AgentId tool;
  final SessionHomePaths paths;
  final TeamProfile? team;
  final MemberBusIdleEndpoint? busIdle;
  final String workingDirectory;
  final bool crossMachine;
}

class CliSessionPersistResult {
  const CliSessionPersistResult({
    this.phase = CliSessionPhase.ready,
    this.warnings = const [],
    this.blocked = false,
  });

  final CliSessionPhase phase;
  final List<String> warnings;
  final bool blocked;
}

class CliSessionInitResult {
  const CliSessionInitResult({
    this.phase = CliSessionPhase.ready,
    this.warnings = const [],
    this.blocked = false,
  });

  final CliSessionPhase phase;
  final List<String> warnings;
  final bool blocked;
}

/// Context for CLI work after [LaunchManifest] has been flushed to the work
/// plane (local disk or SSH batch).
final class PostManifestFlushContext {
  const PostManifestFlushContext({
    required this.workFs,
    required this.workHome,
    required this.environment,
    this.remoteRunner,
    this.reportDetail,
  });

  /// Work-plane filesystem (local or SFTP).
  final AgentWritableFileSystem workFs;

  /// Real user home on the work plane (`RuntimeContext.home`).
  final String workHome;

  /// Staged launch environment (includes fake `HOME` when applicable).
  final Map<String, String> environment;

  /// Non-null on SSH/Termux work planes — prefer one remote script over SFTP.
  final WorkPlaneScriptRunner? remoteRunner;

  /// Optional progress detail for the provision UI (`cursor-home-passthrough`).
  final void Function(String detail)? reportDetail;
}

/// Tool-specific session persistence, phased initialization, post-flush work,
/// and on-disk CONFIG_DIR layout.
abstract interface class CliSessionCapability implements AgentCapability {
  /// Create warm tier dirs, symlinks, manifest; idempotent.
  Future<CliSessionPersistResult> ensurePersisted(CliSessionPersistContext ctx);

  /// Run phase machine up to [targetPhase] or until blocked.
  Future<CliSessionInitResult> initialize(
    CliSessionInitContext ctx, {
    CliSessionPhase targetPhase = CliSessionPhase.ready,
  });

  /// Session/tab close or member dispose: flush manifest, optional checkpoint.
  Future<void> finalize(CliSessionFinalizeContext ctx);

  /// Whether PTY connect is allowed for this member right now.
  CliSessionGateDecision gateConnect(CliSessionGateContext ctx);

  /// Manifest phase when [ctx.paths] is set; null when unknown.
  CliSessionPhase? peekSessionPhase(CliSessionGateContext ctx);

  /// Optional per-CLI work after session trees exist on the work plane.
  /// CLIs without post-flush work fall back to [NoopCliSessionCapability].
  Future<void> afterManifestFlush(PostManifestFlushContext ctx);

  /// Resolves the on-disk CONFIG_DIR a CLI reads for a session/member.
  ///
  /// Most CLIs use the standard `sessionRuntimeToolDir` via
  /// [DefaultCliConfigLayout]. A CLI whose layout differs (cursor isolates a
  /// fake `$HOME`) overrides so the knowledge lives in one capability instead
  /// of `if (cli == …)` branches scattered across services.
  String sessionConfigDir(
    RuntimeLayout layout,
    AgentId tool, {
    required String workspaceId,
    required String sessionId,
    String? memberId,
    String? teamId,
  });

  /// Canonical fake `$HOME` root before host-specific preparation (junction).
  ///
  /// Null when this CLI does not isolate resources under a member home tree
  /// (most CLIs use [sessionConfigDir] only).
  String? sessionIsolatedHomeRoot(
    RuntimeLayout layout,
    AgentId tool, {
    required String workspaceId,
    required String sessionId,
    String? memberId,
    String? teamId,
  });

  /// Host-specific preparation so resource writers hit the resolved home path
  /// (e.g. Windows junction). Only called when [sessionIsolatedHomeRoot] is
  /// non-null.
  Future<String> prepareSessionIsolatedHome({
    required AgentWritableFileSystem fs,
    required String canonicalHome,
  });

  /// Hook directory + optional sidecar config for [CliResourceProvisioner].
  SessionHookMaterializationPaths hookMaterializationPaths({
    required p.Context pathContext,
    required String memberToolDir,
    String? memberHome,
    TeamMemberConfig? member,
  });
}

/// Standard layout: the session tool dir *is* the CONFIG_DIR.
final class DefaultCliConfigLayout
    implements CliSessionCapability, SessionConfigLocatorCapability {
  const DefaultCliConfigLayout();

  @override
  List<String> get configDirEnvKeys => const ['HOME', 'USERPROFILE'];

  @override
  String? sessionMemberPathSegment({
    required TeamMode teamMode,
    required String memberId,
  }) =>
      teamMode == TeamMode.mixed ? MemberPathCodec.safeSegment(memberId) : null;

  @override
  Future<CliSessionPersistResult> ensurePersisted(
    CliSessionPersistContext ctx,
  ) async => const CliSessionPersistResult();

  @override
  Future<CliSessionInitResult> initialize(
    CliSessionInitContext ctx, {
    CliSessionPhase targetPhase = CliSessionPhase.ready,
  }) async => const CliSessionInitResult();

  @override
  Future<void> finalize(CliSessionFinalizeContext ctx) async {}

  @override
  CliSessionGateDecision gateConnect(CliSessionGateContext ctx) =>
      const CliSessionGateDecision(allowed: true);

  @override
  CliSessionPhase? peekSessionPhase(CliSessionGateContext ctx) => null;

  @override
  Future<void> afterManifestFlush(PostManifestFlushContext ctx) async {}

  @override
  String sessionConfigDir(
    RuntimeLayout layout,
    AgentId tool, {
    required String workspaceId,
    required String sessionId,
    String? memberId,
    String? teamId,
  }) => layout.sessionRuntimeToolDir(
    workspaceId,
    sessionId,
    tool.value,
    memberId: memberId,
  );

  @override
  String? sessionIsolatedHomeRoot(
    RuntimeLayout layout,
    AgentId tool, {
    required String workspaceId,
    required String sessionId,
    String? memberId,
    String? teamId,
  }) => null;

  @override
  Future<String> prepareSessionIsolatedHome({
    required AgentWritableFileSystem fs,
    required String canonicalHome,
  }) async => canonicalHome;

  @override
  SessionHookMaterializationPaths hookMaterializationPaths({
    required p.Context pathContext,
    required String memberToolDir,
    String? memberHome,
    TeamMemberConfig? member,
  }) => (hooksDir: pathContext.join(memberToolDir, 'hooks'), configPath: null);
}
