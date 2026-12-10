import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import '../cli/agent_capability_catalog.dart';

/// Dropdown sentinel for the blank custom HTTP template (not persisted).
const kManagedProviderQuickPresetCustomId = '__custom__';

/// The app's aggregated view of everything agent packages contribute to the
/// balance & usage feature.
///
/// Built from the live capability catalog, so adding an agent package (and
/// registering its capability) makes its presets, query engines and CLI
/// credential reader available without touching app code.
class ManagedProviderCatalog {
  ManagedProviderCatalog({required AgentCapabilityCatalog registry})
    : _registry = registry,
      _fixedPresets = null,
      _fixedQueries = null,
      _fixedReaders = null;

  /// A catalog over explicit contributions, for callers that own a fixed set
  /// of engines instead of the live package registry.
  ManagedProviderCatalog.fromContributions({
    Iterable<ManagedProviderPreset> presets = const [],
    Iterable<ManagedProviderUsageQuery> queries = const [],
    Map<AgentId, ManagedProviderCliCredentialReader> credentialReaders = const {},
  }) : _registry = null,
       _fixedPresets = List.unmodifiable(presets),
       _fixedQueries = List.unmodifiable(queries),
       _fixedReaders = Map.unmodifiable(credentialReaders);

  final AgentCapabilityCatalog? _registry;
  final List<ManagedProviderPreset>? _fixedPresets;
  final List<ManagedProviderUsageQuery>? _fixedQueries;
  final Map<AgentId, ManagedProviderCliCredentialReader>? _fixedReaders;

  Iterable<ManagedProviderUsageCapability> get _capabilities {
    final registry = _registry;
    if (registry == null) return const [];
    return [
      for (final definition in registry.all)
        ...registry.capabilitiesOf<ManagedProviderUsageCapability>(
          definition.id,
        ),
    ];
  }

  /// Presets in catalog order, deduplicated by id (first contribution wins).
  late final List<ManagedProviderPreset> presets = List.unmodifiable(
    _fixedPresets ??
        () {
          final seen = <String>{};
          return [
            for (final capability in _capabilities)
              for (final preset in capability.presets)
                if (seen.add(preset.id)) preset,
          ];
        }(),
  );

  /// Query engines deduplicated by id (first contribution wins).
  late final List<ManagedProviderUsageQuery> queries = List.unmodifiable(
    _fixedQueries ??
        () {
          final seen = <String>{};
          return [
            for (final capability in _capabilities)
              for (final query in capability.queries)
                if (seen.add(query.id)) query,
          ];
        }(),
  );

  late final Map<String, ManagedProviderPreset> _presetsById = {
    for (final preset in presets) preset.id: preset,
  };

  late final Map<String, ManagedProviderUsageQuery> _queriesById = {
    for (final query in queries) query.id: query,
  };

  ManagedProviderPreset? presetById(String id) => _presetsById[id.trim()];

  ManagedProviderUsageQuery? queryById(String id) => _queriesById[id.trim()];

  /// Quick-preset dropdown ids: every preset plus the custom sentinel.
  List<String> get quickPresetOptionIds => List.unmodifiable([
    ...presets.map((preset) => preset.id),
    kManagedProviderQuickPresetCustomId,
  ]);

  /// CLIs that can supply a managed-provider entry's login credentials.
  Iterable<AgentId> get clisWithCredentialReader {
    final fixed = _fixedReaders;
    if (fixed != null) return fixed.keys;
    final registry = _registry;
    if (registry == null) return const [];
    return [
      for (final definition in registry.all)
        if (registry
            .capabilitiesOf<ManagedProviderUsageCapability>(definition.id)
            .any((capability) => capability.credentialReader != null))
          definition.id,
    ];
  }

  ManagedProviderCliCredentialReader? credentialReaderFor(AgentId cli) {
    final fixed = _fixedReaders?[cli];
    if (fixed != null) return fixed;
    final registry = _registry;
    if (registry == null) return null;
    for (final capability
        in registry.capabilitiesOf<ManagedProviderUsageCapability>(cli)) {
      final reader = capability.credentialReader;
      if (reader != null) return reader;
    }
    return null;
  }

  /// Presets that track an official app-provider preset id.
  List<ManagedProviderPreset> presetsForAppProviderPreset(
    String appProviderPresetId,
  ) {
    final id = appProviderPresetId.trim();
    if (id.isEmpty) return const [];
    return List.unmodifiable(
      presets.where((preset) => preset.appProviderPresetIds.contains(id)),
    );
  }
}
