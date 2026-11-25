import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../opencode_config.dart';
import 'opencode_model_catalog.dart';
import 'opencode_model_namespace.dart';
import 'opencode_models_service.dart';

/// OpenCode model catalog from the live models.dev fetch, falling back to the
/// built-in static [OpencodeModelCatalog] (offline / first run before fetch).
final class OpencodeCatalogSource implements ModelCatalogSource {
  const OpencodeCatalogSource(this._modelsService);

  final OpencodeModelsService? _modelsService;

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    final catalogKey = provider != null
        ? opencodeStagingProviderKey(provider)
        : providerId;
    final primary = _modelsForCatalogKey(catalogKey);
    if (provider == null) return primary;
    // One catalog row spans two upstream namespaces: the paid subscription and
    // the free Zen tier. The picker lists both, grouped by `modelGroups`.
    if (opencodeSubscriptionKey(provider).isEmpty) return primary;
    final zen = _modelsForCatalogKey(OpencodeModelNamespace.zen);
    return [
      ...primary,
      for (final model in zen)
        if (!primary.contains(model)) model,
    ];
  }

  List<String> _modelsForCatalogKey(String catalogKey) =>
      catalogModelsFor(_modelsService, catalogKey);
}

/// Live `models.dev` ids for [catalogKey], falling back to the built-in table.
List<String> catalogModelsFor(
  OpencodeModelsService? service,
  String catalogKey,
) {
  final live = service?.modelIdsFor(providerId: catalogKey) ?? const <String>[];
  if (live.isNotEmpty) return live;
  return OpencodeModelCatalog.knownModelsForProvider(catalogKey);
}
