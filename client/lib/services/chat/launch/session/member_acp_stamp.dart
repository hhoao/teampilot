import 'package:teampilot_common/agent_id.dart';

import '../../../../models/app_session.dart';
import '../../../../models/session_member_binding.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import '../../session/chat_tab.dart';
import 'launch_acp_policy.dart';

bool _memberAcpSupported({
  required AgentExecutionCapabilities executionCapabilities,
  required String targetId,
  required AgentId? cli,
}) =>
    acpAvailabilityFor(
      executionCapabilities: executionCapabilities,
      cli: cli,
      targetId: targetId,
    ) !=
    AcpAvailability.unsupported;

bool resolveMemberBindingAcp({
  required AgentExecutionCapabilities executionCapabilities,
  required String targetId,
  required AgentId? cli,
  required bool requested,
}) {
  if (!_memberAcpSupported(
    executionCapabilities: executionCapabilities,
    targetId: targetId,
    cli: cli,
  )) {
    return false;
  }
  return resolveAcpOnTarget(
    executionCapabilities: executionCapabilities,
    cli: cli,
    targetId: targetId,
    requested: requested,
  );
}

/// Stamps member bindings with ACP from CLI settings seeds.
///
/// ACP-only CLIs are forced whenever the target supports ACP. Team session
/// `acp` stays on the session, not on this list. Every seat follows the CLI
/// preference; only the launch target's transport and the CLI's ACP capability
/// gate it.
List<SessionMemberBinding> stampMemberAcp({
  required AgentExecutionCapabilities executionCapabilities,
  required List<SessionMemberBinding> members,
  required Map<String, String> memberTargets,
  MemberAcpSeed acpSeed = alwaysAcpMemberSeed,
  LaunchSecurityPolicy acpPermission = LaunchSecurityPolicy.fullAccess,
}) {
  return [
    for (final member in members)
      _bindingWithAcp(member, switch (memberTargets[member.rosterMemberId]) {
        final String targetId => resolveMemberBindingAcp(
          executionCapabilities: executionCapabilities,
          targetId: targetId,
          cli: member.cli,
          requested: switch (member.cli) {
            final cli? => acpSeed(cli),
            null => false,
          },
        ),
        null => false,
      }, acpPermission),
  ];
}

SessionMemberBinding _bindingWithAcp(
  SessionMemberBinding member,
  bool acp,
  LaunchSecurityPolicy acpPermission,
) {
  final resolvedPermission = acp
      ? acpPermission
      : LaunchSecurityPolicy.fullAccess;
  if (member.isAcp == acp && member.acpPermission == resolvedPermission) {
    return member;
  }
  return SessionMemberBinding(
    rosterMemberId: member.rosterMemberId,
    taskId: member.taskId,
    typeId: member.typeId,
    cli: member.cli,
    nativeSessionIds: member.nativeSessionIds,
    protocol: acp ? AgentProtocol.acp : AgentProtocol.tui,
    acpPermission: resolvedPermission,
  );
}

bool shouldAttachMemberAcp({
  required AgentExecutionCapabilities executionCapabilities,
  required AppSession session,
  required String memberId,
  required String targetId,
}) {
  if (!isAcpChatSeat(session, memberId)) return false;
  final cli = session.bindingFor(memberId)?.cli;
  return _memberAcpSupported(
    executionCapabilities: executionCapabilities,
    targetId: targetId,
    cli: cli,
  );
}
