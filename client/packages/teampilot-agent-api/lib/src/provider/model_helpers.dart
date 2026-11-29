import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// How member / workspace UI should collect a model id for a provider.
enum ProviderModelPickerMode {
  /// Provider bundles models (e.g. Claude official); no member model field.
  hidden,

  /// Pick from catalog only ([ProviderModelPickerMode.catalogDropdown]).
  catalogDropdown,

  /// Catalog dropdown plus free-form custom model id entry.
  catalogWithCustomEntry,
}

/// Role a model plays within a tier-aware CLI's launch config.
enum ProviderModelTier {
  /// Serves the main tiers (Claude sonnet/opus + the primary model id).
  standard('standard'),

  /// Serves the cheap/fast background tier (Claude haiku).
  background('background');

  const ProviderModelTier(this.value);

  final String value;

  static ProviderModelTier fromJson(Object? raw) {
    final s = raw?.toString().trim().toLowerCase() ?? '';
    for (final tier in ProviderModelTier.values) {
      if (tier.value == s) return tier;
    }
    return ProviderModelTier.standard;
  }
}

/// The model id flagged as the [ProviderModelTier.background] tier in the
/// provider's `config['models']`, or '' when none is designated.
String backgroundModelFromProvider(AppProviderConfig? provider) {
  if (provider == null) return '';
  final rawModels = provider.config['models'];
  if (rawModels is! Map) return '';
  for (final entry in rawModels.entries) {
    final value = entry.value;
    if (value is! Map) continue;
    final role = ProviderModelTier.fromJson(value['role']);
    if (role != ProviderModelTier.background) continue;
    final model = (value['model'] as String? ?? '').trim();
    return model.isNotEmpty ? model : entry.key.toString().trim();
  }
  return '';
}

/// Merges a CLI built-in catalog with models declared on [AppProviderConfig].
List<String> mergeProviderModelCandidates({
  required Iterable<String> builtInCatalog,
  required AppProviderConfig? provider,
  required String currentModel,
}) {
  final names = <String>{...builtInCatalog};
  if (provider != null) {
    names.addAll(modelsDeclaredOnProvider(provider));
  }
  final trimmed = currentModel.trim();
  if (trimmed.isNotEmpty) {
    names.add(trimmed);
  }
  return names.toList()..sort();
}

/// Reads `defaultModel` and `config.models` from a saved provider row.
List<String> modelsDeclaredOnProvider(AppProviderConfig provider) {
  final names = <String>{};
  final defaultModel = provider.defaultModel.trim();
  if (defaultModel.isNotEmpty) {
    names.add(defaultModel);
  }
  final rawModels = provider.config['models'];
  if (rawModels is Map) {
    for (final entry in rawModels.entries) {
      final id = entry.key.toString().trim();
      if (entry.value is Map) {
        final modelJson = Map<String, Object?>.from(entry.value as Map);
        final name = (modelJson['name'] as String? ?? '').trim();
        final model = (modelJson['model'] as String? ?? '').trim();
        if (name.isNotEmpty) names.add(name);
        if (model.isNotEmpty) names.add(model);
      } else if (id.isNotEmpty) {
        names.add(id);
      }
    }
  }
  return names.toList();
}

/// Number of models declared on [provider] for list/detail badges.
///
/// UI gates visibility via [ProviderCapability.showModelCount] — this
/// only counts what the provider row actually declares, with no CLI identity.
int providerModelCount(AppProviderConfig provider) {
  final rawModels = provider.config['models'];
  if (rawModels is Map) return rawModels.length;
  return provider.defaultModel.trim().isEmpty ? 0 : 1;
}
