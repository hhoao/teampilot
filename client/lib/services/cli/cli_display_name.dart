import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../l10n/l10n_extensions.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';

/// UI display name via [CliExecutableCapability]; falls back to the raw
/// [AgentId.value].
String cliDisplayName(
  AgentId id,
  AppLocalizations l10n, {
  required AgentCapabilityCatalog registry,
}) {
  final cap = registry.capability<CliExecutableCapability>(id);
  if (cap != null) return l10n.appProviderToolLabel(cap.labelKey);
  return id.value;
}

/// Resolves a launch name from the selected agent's capability, never from its
/// executable basename. Sessions without an agent (workspace shells) use CLI.
String cliDisplayNameForLaunch(
  AgentId? id,
  AgentExecutionCapabilities capabilities,
) {
  if (id == null) return 'CLI';
  final labelKey = capabilities
      .capability<CliExecutableCapability>(id)
      ?.labelKey;
  return labelKey == null ? 'CLI' : l10n.appProviderToolLabel(labelKey);
}
