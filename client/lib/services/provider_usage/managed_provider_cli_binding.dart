import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../cli/agent_capability_catalog.dart';

/// Per-entry CLI provider row binding for managed-provider CLI logins.
///
/// A managed-provider entry that uses a CLI login owns a dedicated CLI
/// provider row (`<cli>-mp-<managedProviderId>`) whose isolated HOME holds that
/// entry's login. A preset carries an intent (`rowId == ''`); the cubit
/// expands it to the entry's row before persistence.
class ManagedProviderCliBinding {
  ManagedProviderCliBinding({required AgentCapabilityCatalog registry})
    : _registry = registry;

  final AgentCapabilityCatalog _registry;

  Iterable<AgentId> get supportedClis => _registry.all
      .where(
        (definition) => _registry
            .capabilitiesOf<ManagedProviderCliBindingCapability>(definition.id)
            .isNotEmpty,
      )
      .map((definition) => definition.id);

  String? sharedRowIdFor(AgentId cli) => _registry
      .capability<ManagedProviderCliBindingCapability>(cli)
      ?.sharedRowId;

  /// Dedicated CLI provider row for a managed-provider entry, or `null` for
  /// CLIs without an official preset.
  AppProviderConfig? rowTemplateFor(
    AgentId cli,
    String managedProviderId,
    String managedProviderName,
  ) {
    final capability = _registry
        .capability<ManagedProviderCliBindingCapability>(cli);
    if (capability == null) return null;
    return capability.rowTemplate(
      managedProviderId: managedProviderCliRowId(cli, managedProviderId),
      managedProviderName: managedProviderName,
    );
  }
}

String managedProviderCliRowId(AgentId cli, String managedProviderId) =>
    '${cli.value}-mp-${managedProviderId.trim()}';
