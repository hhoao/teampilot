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
import '../../../models/team_config.dart';
import '../../../models/workspace.dart';
import '../../../repositories/session_repository.dart';
import '../../../services/chat/launch/session/launch_acp_policy.dart';
import '../../../services/chat/launch/session/session_member_cli_locks.dart';
import '../../../services/chat/launch/session/team_session_member_plan.dart';
import '../../../services/chat/session/chat_tab.dart';
import '../../../services/cli/registry/cli_tool_registry.dart';
import '../../../services/cli/registry/cli_tool_registry_scope.dart';
import '../../../widgets/compose/compose_chrome.dart';
import 'claude_acp_launch_switch.dart';

/// Final ACP flag for the landing surface.
bool willLaunchAcp({
  required AgentIdentityRef? cli,
  required bool requested,
  required String targetId,
}) => resolveAcpOnTarget(cli: cli, targetId: targetId, requested: requested);

/// Whether Landing should show the ACP Ask / Full access permission chip.
bool showLandingAcpPermissionChip({
  required bool isPersonal,
  required AgentIdentityRef? cli,
  required bool requested,
  required String targetId,
  List<SessionMemberBinding> stampedMembers = const [],
}) {
  if (isPersonal) {
    return willLaunchAcp(cli: cli, requested: requested, targetId: targetId);
  }
  return stampedMembers.any((member) => member.acp);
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
  required TeamProfile team,
  required Workspace workspace,
  required bool seedClaudeMemberAcp,
  required bool seedCodexMemberAcp,
  required bool seedCursorMemberAcp,
  bool seedOpencodeMemberAcp = true,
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
      members: plan.members,
      memberTargets: plan.memberTargets,
      seedClaudeMemberAcp: seedClaudeMemberAcp,
      seedCodexMemberAcp: seedCodexMemberAcp,
      seedCursorMemberAcp: seedCursorMemberAcp,
      seedOpencodeMemberAcp: seedOpencodeMemberAcp,
      acpPermission: acpPermission,
    );
  } on Object {
    return const [];
  }
}

/// Personal uses [launchCli]; mixed prefers an ACP member whose policies include ask.
AgentIdentityRef? landingAcpPolicyCli({
  required bool isPersonal,
  required AgentIdentityRef? launchCli,
  required List<SessionMemberBinding> stampedMembers,
  required Set<LaunchSecurityPolicy> Function(AgentIdentityRef cli)
  policiesForAcp,
}) {
  if (isPersonal) return launchCli;
  AgentIdentityRef? fallback;
  for (final member in stampedMembers) {
    final cli = member.cli;
    if (!member.acp || cli == null) continue;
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
  required AgentIdentityRef? launchCli,
  required bool requested,
  required List<SessionMemberBinding> stampedMembers,
  required LaunchSecurityPolicy current,
  required CliToolRegistry registry,
  required AppLocalizations l10n,
  required ValueChanged<LaunchSecurityPolicy> onSelected,
  required String targetId,
}) {
  if (!showLandingAcpPermissionChip(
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
  required AgentIdentityRef? launchCli,
  required AppLocalizations l10n,
  TeamProfile? selectedTeam,
  Workspace? workspace,
  required String targetId,
  List<CliPreset> presets = const [],
}) {
  final current = watchAcpPermissionDefault(context);
  final stamped = !isPersonal && selectedTeam != null && workspace != null
      ? stampedLandingMembers(
          team: selectedTeam,
          workspace: workspace,
          seedClaudeMemberAcp: readAcpDefault(context, const AgentId('claude')),
          seedCodexMemberAcp: readAcpDefault(context, const AgentId('codex')),
          seedCursorMemberAcp: readAcpDefault(context, const AgentId('cursor')),
          seedOpencodeMemberAcp: readAcpDefault(
            context,
            const AgentId('opencode'),
          ),
          globalPresets: presets,
          acpPermission: current,
        )
      : const <SessionMemberBinding>[];
  final registry =
      CliToolRegistryScope.maybeOf(context) ?? CliToolRegistry.builtIn();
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
  required CliToolRegistry registry,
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
  final registry =
      CliToolRegistryScope.maybeOf(context) ?? CliToolRegistry.builtIn();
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
