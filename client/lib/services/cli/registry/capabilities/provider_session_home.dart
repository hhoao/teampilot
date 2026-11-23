import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../../resource/providers/hook_library_contribution_provider.dart';
import '../config_profile/config_profile_context.dart';
import './provider_session_home.dart';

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
  final AgentIdentityRef tool;
  final TeamProfile? team;
  final TeamMemberConfig? member;
  final List<TeamMemberConfig> members;
  final String? workingDirectory;
  final List<String> additionalDirectories;

  /// Work-plane delegate: session runtime trees, settings writes, hooks.
  final ConfigProfileDelegate paths;

  /// Control-plane paths: provider catalog and home credential reads.
  final ConfigProfilePaths catalog;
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

/// Environment + warnings produced by [ProviderCapability.materializeSessionHome].
class SessionHomeContribution {
  const SessionHomeContribution({
    this.environment = const {},
    this.warnings = const [],
  });

  final Map<String, String> environment;
  final List<String> warnings;
}

/// Converts a launch context into session-home inputs for [materializeSessionHome].
SessionHomeContext sessionHomeContextFromLaunch(
  ConfigProfileLaunchContext ctx,
  AgentIdentityRef tool, {
  String? resolvedProviderId,
  String? credentialBasePath,
}) {
  return SessionHomeContext(
    workspaceId: ctx.workspaceId,
    teamId: ctx.teamId,
    sessionId: ctx.sessionId,
    scope: ctx.scope,
    tool: tool,
    team: ctx.team,
    member: ctx.member,
    members: ctx.members,
    workingDirectory: ctx.workingDirectory,
    additionalDirectories: ctx.additionalDirectories,
    paths: ctx.paths,
    catalog: ctx.catalog,
    leadSessionId: ctx.leadSessionId,
    busIdle: ctx.busIdle,
    agentStatus: ctx.agentStatus,
    preset: ctx.preset,
    memberId: ctx.memberId,
    sessionExpertKey: ctx.sessionExpertKey,
    resolvedExpert: ctx.resolvedExpert,
    resourceProviders: ctx.resourceProviders,
    promptAlreadyMaterialized: ctx.promptAlreadyMaterialized,
    hooksAlreadyMaterialized: ctx.hooksAlreadyMaterialized,
    hooks: _sessionHomeHookEntries(ctx.resourceProviders),
    hookLibraryProvider: _sessionHomeHookProvider(ctx.resourceProviders),
    crossMachine: ctx.crossMachine,
    resolvedProviderId: resolvedProviderId,
    credentialBasePath: credentialBasePath,
    isSimple: ctx.isSimple,
    workPlaneOs: ctx.workPlaneOs,
  );
}

List<HookEntry> _sessionHomeHookEntries(ResourceProviderSet providers) {
  for (final provider in providers.hooks) {
    if (provider case UserHookContributionProvider(:final entries)) {
      return entries;
    }
  }
  return const [];
}

HookContributionProvider? _sessionHomeHookProvider(
  ResourceProviderSet providers,
) {
  for (final provider in providers.hooks) {
    if (provider.providerId == 'user-library') return provider;
  }
  return null;
}

/// Returns every hook source injected at the launch boundary. The raw fields
/// below remain only for older SessionHomeContext callers; new resource
/// callers must flow through this complete provider set.
List<HookContributionProvider> sessionHomeHookProviders(
  SessionHomeContext context,
) {
  if (context.resourceProviders.hooks.isNotEmpty) {
    return List.unmodifiable(context.resourceProviders.hooks);
  }
  if (context.hookLibraryProvider != null) {
    return [context.hookLibraryProvider!];
  }
  if (context.hooks.isNotEmpty) {
    return [UserHookContributionProvider(entries: context.hooks)];
  }
  return const [];
}

/// Renders a member's session-home files for one CLI.
///
/// Stays host-side (it needs [ConfigProfileDelegate] and the host layout);
/// the rest of [ProviderCapability] lives in api.
abstract interface class SessionHomeMaterializer implements AgentCapability {
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  );
}
