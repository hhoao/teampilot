import 'dart:async';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../cubits/chat_cubit.dart';
import '../../../cubits/session/acp/acp_chat_runtime_cubit.dart';
import '../../../cubits/session_preferences_cubit.dart';
import '../../../l10n/app_localizations.dart';
import '../../../models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../models/session_member_binding.dart';
import '../../../models/workspace.dart';
import '../../../repositories/session_repository.dart';
import '../../../services/chat/launch/session/launch_acp_policy.dart';
import '../../../services/chat/launch/session/session_member_cli_locks.dart';
import '../../../services/chat/launch/session/team_session_member_plan.dart';
import '../../../services/chat/session/chat_tab.dart';
import '../../../services/acp/acp_session.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../../../widgets/compose/compose_chrome.dart';
import 'acp_launch_defaults.dart';

/// Final ACP flag for the landing surface.
bool willLaunchAcp({
  required AgentExecutionCapabilities executionCapabilities,
  required AgentId? cli,
  required bool requested,
  required String targetId,
}) => resolveAcpOnTarget(
  executionCapabilities: executionCapabilities,
  cli: cli,
  targetId: targetId,
  requested: requested,
);

/// Whether Landing should show the ACP Ask / Full access permission chip.
bool showLandingAcpPermissionChip({
  required AgentExecutionCapabilities executionCapabilities,
  required bool isPersonal,
  required AgentId? cli,
  required bool requested,
  required String targetId,
  List<SessionMemberBinding> stampedMembers = const [],
}) {
  if (isPersonal) {
    return willLaunchAcp(
      executionCapabilities: executionCapabilities,
      cli: cli,
      requested: requested,
      targetId: targetId,
    );
  }
  return stampedMembers.any((member) => member.isAcp);
}

/// Whether the live session still needs the security-mode control.
///
/// A real mode list (two or more entries) is the agent's own permission
/// authority — Claude lists its permission modes there. The mode chip becomes
/// the single control; showing the security submenu too would duplicate it and
/// the two would drift out of sync.
bool showAcpSecurityControl(AcpModeState? modeState) =>
    modeState == null || modeState.options.length < 2;

/// Modes the agent advertised, labelled by the package's declaration.
///
/// ACP only reports mode ids in `session/new|load|resume`, so the package's
/// [AcpModeCatalogCapability.declaredModes] supplies names, hints and the
/// full-access gate. Ids the package does not know keep their raw id so a
/// newly shipped mode is never hidden; a declared mode the launch policy gates
/// (full-access-only) is dropped instead of being treated as unknown.
List<AcpModeDescriptor> advertisedAcpModes({
  required List<AcpModeDescriptor> declared,
  required List<String> ids,
  required bool fullAccess,
}) {
  if (ids.isEmpty) return const [];
  final known = {for (final mode in declared) mode.id: mode};
  final visible = {
    for (final mode in visibleDeclaredModes(declared, fullAccess: fullAccess))
      mode.id: mode,
  };
  final modes = <AcpModeDescriptor>[];
  for (final id in ids) {
    final shown = visible[id];
    if (shown != null) {
      modes.add(shown);
    } else if (!known.containsKey(id)) {
      // Not in the package table at all: the agent shipped a new mode, keep
      // its raw id rather than hiding a real option.
      modes.add(AcpModeDescriptor(id: id, nameKey: id));
    }
    // A declared mode the launch policy hides (a full-access-only one) is
    // dropped instead of being treated as unknown.
  }
  return modes;
}

/// Compose chrome for ACP Ask vs Full access, or null when the pair is incomplete.
ComposePermissionControl? acpComposePermissionControl({
  required LaunchSecurityPolicy current,
  required Set<LaunchSecurityPolicy> supported,
  required AppLocalizations l10n,
  required ValueChanged<LaunchSecurityPolicy> onSelected,
}) {
  if (supported.length <= 1 ||
      !supported.contains(LaunchSecurityPolicy.ask) ||
      !supported.contains(LaunchSecurityPolicy.fullAccess)) {
    return null;
  }
  return ComposePermissionControl(
    launchSecurityPolicy: current,
    supportedPolicies: supported,
    defaultLabel: l10n.acp.permissionAskLabel,
    fullAccessLabel: l10n.acp.permissionFullAccessLabel,
    askLabel: l10n.acp.permissionAskLabel,
    onSelected: onSelected,
  );
}

/// Landing mixed members stamped the same way session create stamps ACP.
List<SessionMemberBinding> stampedLandingMembers({
  required AgentExecutionCapabilities executionCapabilities,
  required TeamProfile team,
  required Workspace workspace,
  MemberAcpSeed acpSeed = alwaysAcpMemberSeed,
  List<CliPreset> globalPresets = const [],
  LaunchSecurityPolicy acpPermission = LaunchSecurityPolicy.fullAccess,
}) {
  try {
    final memberClis = resolveSessionMemberCliLocks(
      team: team,
      rosterMembers: team.members,
      globalPresets: globalPresets,
    );
    final plan = buildTeamSessionMemberPlan(
      workspace: workspace,
      teamId: team.id,
      rosterMembers: team.members,
      memberClis: memberClis,
    );
    return stampMemberAcp(
      executionCapabilities: executionCapabilities,
      members: plan.members,
      memberTargets: plan.memberTargets,
      acpSeed: acpSeed,
      acpPermission: acpPermission,
    );
  } on Object {
    return const [];
  }
}

/// Personal uses [launchCli]; mixed prefers an ACP member whose policies include ask.
AgentId? landingAcpPolicyCli({
  required bool isPersonal,
  required AgentId? launchCli,
  required List<SessionMemberBinding> stampedMembers,
  required Set<LaunchSecurityPolicy> Function(AgentId cli) policiesForAcp,
}) {
  if (isPersonal) return launchCli;
  AgentId? fallback;
  for (final member in stampedMembers) {
    final cli = member.cli;
    if (!member.isAcp || cli == null) continue;
    fallback ??= cli;
    final policies = policiesForAcp(cli);
    if (policies.contains(LaunchSecurityPolicy.ask) &&
        policies.contains(LaunchSecurityPolicy.fullAccess)) {
      return cli;
    }
  }
  return fallback;
}

ComposePermissionControl? buildLandingAcpComposePermissionControl({
  required bool isPersonal,
  required AgentId? launchCli,
  required bool requested,
  required List<SessionMemberBinding> stampedMembers,
  required LaunchSecurityPolicy current,
  required AgentCapabilityCatalog registry,
  required AppLocalizations l10n,
  required ValueChanged<LaunchSecurityPolicy> onSelected,
  required String targetId,
}) {
  if (!showLandingAcpPermissionChip(
    executionCapabilities: registry.executionCapabilities,
    isPersonal: isPersonal,
    cli: launchCli,
    requested: requested,
    stampedMembers: stampedMembers,
    targetId: targetId,
  )) {
    return null;
  }
  final cli = landingAcpPolicyCli(
    isPersonal: isPersonal,
    launchCli: launchCli,
    stampedMembers: stampedMembers,
    policiesForAcp: (tool) =>
        registry.launchSecurityFor(tool).policiesFor(acp: true),
  );
  if (cli == null) return null;
  return acpComposePermissionControl(
    current: current,
    supported: registry.launchSecurityFor(cli).policiesFor(acp: true),
    l10n: l10n,
    onSelected: onSelected,
  );
}

ComposePermissionControl? landingAcpPermissionControl({
  required BuildContext context,
  required bool isPersonal,
  required AgentId? launchCli,
  required AppLocalizations l10n,
  TeamProfile? selectedTeam,
  Workspace? workspace,
  required String targetId,
  List<CliPreset> presets = const [],
}) {
  final current = watchAcpPermissionDefault(context);
  final registry = AgentCatalogScope.of(context);
  final stamped = !isPersonal && selectedTeam != null && workspace != null
      ? stampedLandingMembers(
          executionCapabilities: registry.executionCapabilities,
          team: selectedTeam,
          workspace: workspace,
          acpSeed: (cli) => readAcpDefault(context, AgentId(cli.value)),
          globalPresets: presets,
          acpPermission: current,
        )
      : const <SessionMemberBinding>[];
  return buildLandingAcpComposePermissionControl(
    isPersonal: isPersonal,
    launchCli: launchCli,
    requested: readAcpDefault(context, launchCli),
    stampedMembers: stamped,
    current: current,
    registry: registry,
    l10n: l10n,
    targetId: targetId,
    onSelected: (policy) {
      unawaited(
        context.read<SessionPreferencesCubit>().setAcpPermissionDefault(policy),
      );
    },
  );
}

ComposePermissionControl? buildSessionAcpComposePermissionControl({
  required AppSession session,
  required String selectedMemberId,
  required AgentCapabilityCatalog registry,
  required AppLocalizations l10n,
  required ValueChanged<LaunchSecurityPolicy> onSelected,
}) {
  final personalAcp = isAcpChatSession(session);
  if (!personalAcp && !isAcpChatSeat(session, selectedMemberId)) {
    return null;
  }
  final cli = personalAcp
      ? session.cli
      : session.bindingFor(selectedMemberId)?.cli;
  if (cli == null) return null;
  final current = personalAcp
      ? session.acpPermission
      : session.bindingFor(selectedMemberId)?.acpPermission ??
            LaunchSecurityPolicy.fullAccess;
  return acpComposePermissionControl(
    current: current,
    supported: registry.launchSecurityFor(cli).policiesFor(acp: true),
    l10n: l10n,
    onSelected: onSelected,
  );
}

ComposePermissionControl? sessionAcpPermissionControl({
  required BuildContext context,
  required AppSession session,
  required String selectedMemberId,
  required AppLocalizations l10n,
  AcpChatRuntimeCubit? runtime,
}) {
  final registry = AgentCatalogScope.of(context);
  return buildSessionAcpComposePermissionControl(
    session: session,
    selectedMemberId: selectedMemberId,
    registry: registry,
    l10n: l10n,
    onSelected: (policy) {
      unawaited(
        applyAcpComposePermission(
          preferences: context.read<SessionPreferencesCubit>(),
          chat: context.read<ChatCubit>(),
          repo: context.read<SessionRepository>(),
          sessionId: session.sessionId,
          memberId: isAcpChatSession(session) ? null : selectedMemberId,
          policy: policy,
          runtime: runtime,
        ),
      );
    },
  );
}

/// Preference + session/seat fact + runtime policy for a mid-session chip change.
Future<void> applyAcpComposePermission({
  required SessionPreferencesCubit preferences,
  required ChatCubit chat,
  required SessionRepository repo,
  required String sessionId,
  String? memberId,
  required LaunchSecurityPolicy policy,
  AcpChatRuntimeCubit? runtime,
}) async {
  runtime?.setPermissionPolicy(policy);
  await preferences.setAcpPermissionDefault(policy);
  await chat.setAcpPermission(
    repo,
    sessionId,
    memberId: memberId,
    policy: policy,
  );
}
