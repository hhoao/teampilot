import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../cli_tool_registry.dart';

export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        PluginCapability,
        PluginComponentKind,
        PluginManifestPaths,
        PluginProvisionContext,
        PluginRuntimeOwnership,
        ResourceRepresentation,
        claudePluginManifestPaths,
        codexPluginManifestPaths,
        cursorPluginManifestPaths,
        flashskyaiPluginManifestPaths,
        neutralPluginManifestPaths;

PluginCapability? pluginCapabilityForTool(
  AgentIdentityRef tool, {
  CliToolRegistry? registry,
}) =>
    (registry ?? CliToolRegistry.builtIn()).capability<PluginCapability>(tool);
