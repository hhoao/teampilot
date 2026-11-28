import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import './plugin_capability.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

enum PluginCliSupportLevel { fullySupported, partiallySupported, notApplicable }

class PluginCliSupportStatus {
  const PluginCliSupportStatus({
    required this.tool,
    required this.level,
    this.dropped = const {},
  });

  final AgentId tool;
  final PluginCliSupportLevel level;
  final Set<PluginComponentKind> dropped;
}

Set<PluginComponentKind> presentPluginComponentKinds(PluginCapabilities caps) {
  final present = <PluginComponentKind>{};
  if (caps.skills.isNotEmpty) present.add(PluginComponentKind.skills);
  if (caps.agents.isNotEmpty) present.add(PluginComponentKind.agents);
  if (caps.commands.isNotEmpty) present.add(PluginComponentKind.commands);
  if (caps.hooks.isNotEmpty) present.add(PluginComponentKind.hooks);
  if (caps.mcpServers.isNotEmpty) present.add(PluginComponentKind.mcp);
  return present;
}

PluginCliSupportStatus analyzePluginCliSupport({
  required PluginCapabilities capabilities,
  required AgentId tool,
  AgentCapabilityCatalog? registry,
}) {
  final present = presentPluginComponentKinds(capabilities);
  if (present.isEmpty) {
    return PluginCliSupportStatus(
      tool: tool,
      level: PluginCliSupportLevel.notApplicable,
    );
  }

  final provisioner = pluginCapabilityForTool(tool, registry: registry);
  if (provisioner == null) {
    return PluginCliSupportStatus(
      tool: tool,
      level: PluginCliSupportLevel.notApplicable,
      dropped: present,
    );
  }

  final supported = provisioner.supported;
  final dropped = present.difference(supported);
  final carried = present.intersection(supported);
  if (carried.isEmpty) {
    return PluginCliSupportStatus(
      tool: tool,
      level: PluginCliSupportLevel.notApplicable,
      dropped: dropped,
    );
  }
  if (dropped.isEmpty) {
    return PluginCliSupportStatus(
      tool: tool,
      level: PluginCliSupportLevel.fullySupported,
    );
  }
  return PluginCliSupportStatus(
    tool: tool,
    level: PluginCliSupportLevel.partiallySupported,
    dropped: dropped,
  );
}

List<PluginCliSupportStatus> analyzePluginCliSupportForLaunchClis(
  PluginCapabilities capabilities, {
  AgentCapabilityCatalog? registry,
}) {
  final reg = registry ?? AgentCatalog.instance;
  return [
    for (final def in reg.launchable)
      analyzePluginCliSupport(
        capabilities: capabilities,
        tool: def.id,
        registry: reg,
      ),
  ];
}

bool pluginCapabilitiesDisclosable(PluginCapabilities capabilities) =>
    presentPluginComponentKinds(capabilities).isNotEmpty;
