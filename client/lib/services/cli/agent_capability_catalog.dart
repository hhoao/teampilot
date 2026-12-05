import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import 'package:teampilot_common/teampilot_common.dart';

/// Package-owned execution capabilities and manifest metadata.
abstract interface class AgentExecutionCapabilities {
  T? capability<T extends AgentCapability>(AgentId id);

  Iterable<T> capabilitiesOf<T extends AgentCapability>(AgentId id);

  kernel.AgentDefinition? definition(AgentId id);

  kernel.AgentManifest? manifest(AgentId id);

  Iterable<kernel.AgentDefinition> get all;
}

/// Manifest-backed protocol helpers for execution capability views.
extension AgentExecutionCapabilitiesView on AgentExecutionCapabilities {
  bool launchesAcpOnly(AgentId? id) {
    if (id == null) return false;
    final protocols = manifest(id)?.supportedProtocols;
    return protocols != null &&
        protocols.contains(kernel.AgentProtocol.acp) &&
        !protocols.contains(kernel.AgentProtocol.tui);
  }

  bool supportsProtocol(AgentId id, kernel.AgentProtocol protocol) =>
      manifest(id)?.supportedProtocols.contains(protocol) ?? false;

  bool canChooseProtocol(AgentId id) =>
      supportsProtocol(id, kernel.AgentProtocol.acp) &&
      supportsProtocol(id, kernel.AgentProtocol.tui);

  bool supportsPtyFallback(AgentId id) => manifest(id)?.ptyFallback ?? true;

  bool usesSeparateAcpAdapter(AgentId id) =>
      capability<AcpSettingsCapability>(id)?.usesSeparateAdapter ?? false;

  Iterable<kernel.AgentDefinition> get launchable => all.where(
    (definition) => definition.manifest.compatibleLaunches.isNotEmpty,
  );
}

/// App capability lookup used by services and widgets.
abstract interface class AgentCapabilityCatalog
    implements ResourceProviderLookup {
  AgentExecutionCapabilities get executionCapabilities;

  T? capability<T extends AgentCapability>(AgentId id);

  Iterable<T> capabilitiesOf<T extends AgentCapability>(AgentId id);

  @override
  Iterable<T> providersOf<T>(AgentId id);

  Iterable<kernel.AgentDefinition> withCapability<T extends AgentCapability>();

  kernel.AgentDefinition? tryGet(AgentId id);

  kernel.AgentMetadata? metadata(AgentId id);

  Iterable<kernel.AgentDefinition> get all;

  Iterable<kernel.AgentDefinition> get launchable;

  Iterable<kernel.AgentDefinition> get nativeTeamLaunchable;

  bool launchesAcpOnly(AgentId? id);

  bool supportsProtocol(AgentId id, kernel.AgentProtocol protocol);

  bool canChooseProtocol(AgentId id);

  bool supportsPtyFallback(AgentId id);

  bool supportsNativeTeam(AgentId id);

  bool supportsMemberAgentPreset(AgentId id);

  MemberAgentPresetCapability? memberAgentPreset(AgentId id);

  String? defaultOfficialProviderId(AgentId id);

  CliSessionCapability lifecycleFor(AgentId id);

  CliLaunchSecurityCapability launchSecurityFor(AgentId id);

  AgentHostEnvironment get hostEnvironment;
}

AgentId? tryDecodeRegisteredAgentId(
  AgentCapabilityCatalog registry,
  Object? raw,
) {
  final parsed = tryDecodeAgentId(raw is AgentId ? raw.value : raw);
  if (parsed == null || registry.tryGet(parsed) == null) return null;
  return parsed;
}

bool isRegisteredAgentId(AgentCapabilityCatalog registry, Object? raw) =>
    tryDecodeRegisteredAgentId(registry, raw) != null;

AgentId decodeRegisteredAgentId(AgentCapabilityCatalog registry, Object? raw) {
  final parsed = tryDecodeRegisteredAgentId(registry, raw);
  if (parsed != null) return parsed;
  assert(
    raw == null || raw.toString().trim().isEmpty,
    'decodeRegisteredAgentId("$raw") matched no registered agent; falling '
    'back to ${kDefaultAgentId.value}.',
  );
  return kDefaultAgentId;
}

/// Kernel-definition view helpers for code migrated off `CliToolDefinition`.
extension AgentDefinitionCatalogView on kernel.AgentDefinition {
  kernel.AgentMetadata get metadata => manifest.metadata;

  bool get isLaunchSupported => manifest.compatibleLaunches.isNotEmpty;

  bool get isNativeTeamSupported => capabilities
      .whereType<TeamBehaviorCapability>()
      .any((capability) => capability.supportsNativeTeam);
}
