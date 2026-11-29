import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;

/// What ACP can do for one CLI on one target, ignoring user preference.
enum AcpAvailability {
  /// CLI has no ACP capability, or the target has no exec channel.
  unsupported,

  /// Both PTY and ACP are possible; the user preference decides.
  optional,

  /// ACP-only CLI; ACP is forced when the target supports it.
  forced,
}

/// Settings seed: does this CLI default to ACP chat (personal + members)?
typedef MemberAcpSeed = bool Function(AgentId cli);

/// Default preference when the host has no per-CLI ACP setting.
bool alwaysAcpMemberSeed(AgentId cli) => true;

Iterable<kernel.AgentProtocol> _protocolsFor(
  AgentExecutionCapabilities executionCapabilities,
  AgentId? cli,
) => cli == null
    ? const []
    : executionCapabilities.manifest(cli)?.supportedProtocols ?? const [];

/// Capability-only check used by launch planning.
bool acpForcedByCli({
  required AgentExecutionCapabilities executionCapabilities,
  required AgentId? cli,
}) {
  final protocols = _protocolsFor(executionCapabilities, cli);
  return protocols.contains(kernel.AgentProtocol.acp) &&
      !protocols.contains(kernel.AgentProtocol.tui);
}

/// Whether ACP can run for [cli] on [targetId], ignoring user preference.
AcpAvailability acpAvailabilityFor({
  required AgentExecutionCapabilities executionCapabilities,
  required AgentId? cli,
  required String targetId,
}) {
  if (cli == null) return AcpAvailability.unsupported;
  final protocols = _protocolsFor(executionCapabilities, cli);
  if (!protocols.contains(kernel.AgentProtocol.acp)) {
    return AcpAvailability.unsupported;
  }
  final kind = runtimeKindOfId(targetId);
  if (kind != RuntimeKind.local && !usesSshTransport(kind)) {
    return AcpAvailability.unsupported;
  }
  if (acpForcedByCli(executionCapabilities: executionCapabilities, cli: cli)) {
    return AcpAvailability.forced;
  }
  return protocols.contains(kernel.AgentProtocol.tui)
      ? AcpAvailability.optional
      : AcpAvailability.unsupported;
}

/// Final ACP flag for one personal session or team seat.
bool resolveAcpOnTarget({
  required AgentExecutionCapabilities executionCapabilities,
  required AgentId? cli,
  required String targetId,
  required bool requested,
}) {
  return switch (acpAvailabilityFor(
    executionCapabilities: executionCapabilities,
    cli: cli,
    targetId: targetId,
  )) {
    AcpAvailability.unsupported => false,
    AcpAvailability.forced => true,
    AcpAvailability.optional => requested,
  };
}

/// True when the user can choose PTY vs ACP for this CLI on this target.
bool canChooseAcpTransport({
  required AgentExecutionCapabilities executionCapabilities,
  required AgentId? cli,
  required String targetId,
}) =>
    acpAvailabilityFor(
      executionCapabilities: executionCapabilities,
      cli: cli,
      targetId: targetId,
    ) ==
    AcpAvailability.optional;
