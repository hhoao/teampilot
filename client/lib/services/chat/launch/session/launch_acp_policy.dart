import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../cli/registry/agent_ports/agent_catalog.dart';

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

/// Default preference when the host has no per-CLI ACP setting.
bool alwaysAcpMemberSeed(AgentIdentityRef cli) => true;

/// Capability-only check used by `AppSession` construction fallbacks.
bool acpForcedByCli(AgentIdentityRef? cli) =>
    AgentCatalog.instance.launchesAcpOnly(cli);

/// Whether ACP can run for [cli] on [targetId], ignoring user preference.
AcpAvailability acpAvailabilityFor({
  required AgentIdentityRef? cli,
  required String targetId,
}) {
  if (cli == null) return AcpAvailability.unsupported;
  final registry = AgentCatalog.instance;
  if (registry.executionCapability<AcpCapability>(cli) == null) {
    return AcpAvailability.unsupported;
  }
  final kind = runtimeKindOfId(targetId);
  if (kind != RuntimeKind.local && !usesSshTransport(kind)) {
    return AcpAvailability.unsupported;
  }
  if (registry.launchesAcpOnly(cli)) return AcpAvailability.forced;
  return registry.canChooseProtocol(cli)
      ? AcpAvailability.optional
      : AcpAvailability.unsupported;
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
