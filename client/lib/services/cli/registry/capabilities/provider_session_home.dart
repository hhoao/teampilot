export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show SessionHomeContext, SessionHomeContribution;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';


import '../config_profile/config_profile_context.dart';
import './provider_session_home.dart';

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
