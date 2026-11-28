import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../l10n/l10n_extensions.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

/// UI display name via [CliExecutableCapability]; falls back to the raw
/// [AgentId.value].
String cliDisplayName(
  AgentId id,
  AppLocalizations l10n, {
  AgentCapabilityCatalog? registry,
}) {
  final cap = (registry ?? AgentCatalog.instance)
      .capability<CliExecutableCapability>(id);
  if (cap != null) return l10n.appProviderToolLabel(cap.labelKey);
  return id.value;
}
