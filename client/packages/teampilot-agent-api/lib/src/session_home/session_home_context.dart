import 'package:equatable/equatable.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../agent_status/member_agent_status_endpoint.dart';
import '../hook/hook_entry.dart';
import '../launch/config_profile_scope.dart';
import '../launch/session_home_paths.dart';
import '../mcp/member_bus_idle_endpoint.dart';
import '../models/cli_preset.dart';
import '../models/discoverable_member.dart';
import '../models/runtime_target.dart';
import '../models/team_config.dart';
import '../resource/hook_contribution_provider.dart';
import '../resource/resource_provider_set.dart';
import 'session_home_delegate.dart';

/// Session-home materialization inputs, mirroring [ConfigProfileLaunchContext].
class SessionHomeContext {
  const SessionHomeContext({
    required this.workspaceId,
    required this.teamId,
    required this.sessionId,
    required this.scope,
    required this.tool,
    required this.paths,
    required this.catalog,
    required this.members,
    this.team,
    this.member,
    this.workingDirectory = '',
    this.additionalDirectories = const [],
    this.leadSessionId,
    this.busIdle,
    this.agentStatus,
    this.preset,
    this.memberId,
    this.sessionExpertKey,
    this.resolvedExpert,
    this.resourceProviders = ResourceProviderSet.empty,
    this.promptAlreadyMaterialized = false,
    this.hooksAlreadyMaterialized = false,
    this.hooks = const [],
    this.hookLibraryProvider,
    this.crossMachine = false,
    this.resolvedProviderId,
    this.credentialBasePath,
    this.isSimple = false,
    this.workPlaneOs,
  });

  final String workspaceId;
  final String teamId;
  final String sessionId;
  final LaunchProfileScope scope;
  final AgentId tool;
  final TeamProfile? team;
  final TeamMemberConfig? member;
  final List<TeamMemberConfig> members;
  final String? workingDirectory;
  final List<String> additionalDirectories;

  /// Work-plane delegate: session runtime trees, settings writes, hooks.
  final SessionHomeDelegate paths;

  /// Control-plane paths: provider catalog and home credential reads.
  final SessionHomePaths catalog;
  final String? leadSessionId;
  final MemberBusIdleEndpoint? busIdle;

  /// Permission / status HTTP hooks (`POST /agent-status`). Stamped at
  /// lifecycle (Task 7); null until then — writers install only when set.
  final MemberAgentStatusEndpoint? agentStatus;
  final CliPreset? preset;
  final String? memberId;
  final String? sessionExpertKey;
  final DiscoverableMember? resolvedExpert;

  final ResourceProviderSet resourceProviders;

  /// True when the staged resource coordinator already wrote this member's
  /// prompt for the target CLI. Legacy session-home callers leave this false.
  final bool promptAlreadyMaterialized;

  /// True when the staged resource coordinator already assembled and wrote
  /// this member's hooks. Legacy session-home callers leave this false.
  final bool hooksAlreadyMaterialized;

  /// 该 seat 生效的用户 hook 条目(staging 按 runtimeBundle.hookIds 解析)。
  final List<HookEntry> hooks;
  final HookContributionProvider? hookLibraryProvider;

  /// True when the work plane is not the control plane (SSH/WSL session).
  final bool crossMachine;

  /// Provider id resolved by the orchestrator when it precedes this call.
  final String? resolvedProviderId;

  /// Control-plane base path for credential artifacts when [crossMachine].
  final String? credentialBasePath;

  /// True when launching Simple (unteamed). Team launches always pass a
  /// non-empty [teamId] even when the [TeamProfile] object is omitted.
  final bool isSimple;

  /// OS of the work plane the agent binary runs on (probed for SSH targets).
  /// Null when unknown; local seats fall back to the host OS.
  final RemoteOs? workPlaneOs;
}

/// Semantic outcome of a non-fatal session-home provisioning problem.
enum SessionHomeWarningKind {
  credentialsMissing,
  providerMissing,
  unavailable,
  generic,
}

/// Stable session-home warning semantics plus an agent-owned diagnostic code.
class SessionHomeWarning extends Equatable {
  const SessionHomeWarning._(this.kind, this.diagnosticCode);

  const SessionHomeWarning.credentialsMissing({
    String diagnosticCode = 'credentials_missing',
  }) : this._(SessionHomeWarningKind.credentialsMissing, diagnosticCode);

  const SessionHomeWarning.providerMissing({
    String diagnosticCode = 'provider_missing',
  }) : this._(SessionHomeWarningKind.providerMissing, diagnosticCode);

  const SessionHomeWarning.unavailable({String diagnosticCode = 'unavailable'})
    : this._(SessionHomeWarningKind.unavailable, diagnosticCode);

  const SessionHomeWarning.generic(this.diagnosticCode)
    : kind = SessionHomeWarningKind.generic;

  final SessionHomeWarningKind kind;
  final String diagnosticCode;

  @override
  List<Object?> get props => [kind, diagnosticCode];
}

/// Environment + warnings produced by [ProviderCapability.materializeSessionHome].
class SessionHomeContribution {
  const SessionHomeContribution({
    this.environment = const {},
    this.warnings = const [],
  });

  final Map<String, String> environment;
  final List<SessionHomeWarning> warnings;
}
