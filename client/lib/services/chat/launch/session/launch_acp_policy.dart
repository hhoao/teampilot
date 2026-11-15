import 'package:teampilot_common/agent_id.dart';
import '../../../../models/runtime_target.dart';
import '../../../cli/registry/capabilities/acp_capability.dart';
import '../../../cli/registry/capabilities/cli_transport_capability.dart';
import '../../../cli/registry/cli_tool_registry.dart';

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
typedef MemberAcpSeed = bool Function(AgentIdentityRef cli);

/// Capability-only check used by `AppSession` construction fallbacks.
bool acpForcedByCli(AgentIdentityRef? cli) =>
    CliToolRegistry.builtIn().launchesAcpOnly(cli);

/// Whether ACP can run for [cli] on [targetId], ignoring user preference.
AcpAvailability acpAvailabilityFor({
  required AgentIdentityRef? cli,
  required String targetId,
}) {
  if (cli == null) return AcpAvailability.unsupported;
  final registry = CliToolRegistry.builtIn();
  if (registry.capability<AcpCapability>(cli) == null) {
    return AcpAvailability.unsupported;
  }
  final kind = runtimeKindOfId(targetId);
  if (kind != RuntimeKind.local && !usesSshTransport(kind)) {
    return AcpAvailability.unsupported;
  }
  if (registry.launchesAcpOnly(cli)) return AcpAvailability.forced;
  final canChoose =
      registry.capability<CliTransportCapability>(cli)?.canChooseTransport ??
      false;
  return canChoose ? AcpAvailability.optional : AcpAvailability.unsupported;
}

/// Final ACP flag for one personal session or team seat.
bool resolveAcpOnTarget({
  required AgentIdentityRef? cli,
  required String targetId,
  required bool requested,
}) {
  return switch (acpAvailabilityFor(cli: cli, targetId: targetId)) {
    AcpAvailability.unsupported => false,
    AcpAvailability.forced => true,
    AcpAvailability.optional => requested,
  };
}

/// True when the user can choose PTY vs ACP for this CLI on this target.
bool canChooseAcpTransport({
  required AgentIdentityRef? cli,
  required String targetId,
}) =>
    acpAvailabilityFor(cli: cli, targetId: targetId) ==
    AcpAvailability.optional;
