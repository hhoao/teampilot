import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../cli/agent_capability_catalog.dart';

/// Per-entry CLI provider row binding for managed-provider `cli:` sources.
///
/// A managed-provider entry that uses an official CLI credential source owns
/// a dedicated CLI provider row (`<cli>-mp-<managedProviderId>`) whose
/// isolated HOME holds that entry's login. Only per-entry sources are
/// recognized: preset templates carry an intent source (`cli:cursor`) that
/// the editor / cubit expands to the per-entry source before persistence.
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

  /// CLI for a per-entry credential source (`cli:<cli>-mp-<entryId>`).
  ///
  /// Legacy shared sources (`cli:cursor-account`, …) and intent sources
  /// (`cli:cursor`) return null — only per-entry sources are valid here.
  AgentId? cliForCredentialSource(String source) {
    final rowId = rowIdForCredentialSource(source);
    if (rowId == null) return null;
    for (final cli in supportedClis) {
      // `<cli>-mp-` with an empty trailing provider id segment is malformed.
      if (rowId == '${cli.value}-mp-') return null;
      if (rowId.startsWith('${cli.value}-mp-')) return cli;
    }
    return null;
  }

  String? rowIdForCredentialSource(String source) {
    const prefix = 'cli:';
    if (!source.startsWith(prefix)) return null;
    final rowId = source.substring(prefix.length).trim();
    return rowId.isEmpty ? null : rowId;
  }

  /// CLI named by a preset intent source (`cli:cursor`, `cli:claude`,
  /// `cli:codex`). Row sources and unknown values return null.
  AgentId? intentCliForSource(String source) {
    final trimmed = source.trim();
    for (final cli in supportedClis) {
      if (trimmed == 'cli:${cli.value}') return cli;
    }
    return null;
  }

  /// Expands an intent source to the entry's per-entry source, or null when
  /// [source] is not an intent source (already per-entry, legacy, non-cli).
  String? resolveIntentSource({
    required String source,
    required String managedProviderId,
  }) {
    final cli = intentCliForSource(source);
    if (cli == null) return null;
    return 'cli:${managedProviderCliRowId(cli, managedProviderId)}';
  }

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
