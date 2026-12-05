import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../opencode_config.dart';
import 'opencode_model_namespace.dart';
import 'opencode_models_service.dart';

/// OpenCode model catalog from the live models.dev fetch + disk cache.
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
    final primary = catalogModelsFor(_modelsService, catalogKey);
    if (provider == null) return primary;
    // One catalog row spans two upstream namespaces: the paid subscription and
    // the free Zen tier. The picker lists both, grouped by `modelGroups`.
    if (opencodeSubscriptionKey(provider).isEmpty) return primary;
    final zen = catalogModelsFor(_modelsService, OpencodeModelNamespace.zen);
    return [
      ...primary,
      for (final model in zen)
        if (!primary.contains(model)) model,
    ];
  }
}

/// Live `models.dev` ids for [catalogKey].
List<String> catalogModelsFor(
  OpencodeModelsService? service,
  String catalogKey,
) => service?.modelIdsFor(providerId: catalogKey) ?? const <String>[];
