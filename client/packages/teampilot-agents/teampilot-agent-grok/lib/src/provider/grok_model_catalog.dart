import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'grok_models_service.dart';

/// Grok's model list comes from the CLI's authenticated ACP `session/new`
/// answer; there is no bundled fallback catalog.
final class GrokCatalogSource implements ModelCatalogSource {
  const GrokCatalogSource(this._modelsService);

  final GrokModelsService? _modelsService;

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) =>
      _modelsService?.modelIdsFor(
        providerId: provider?.id.trim().isNotEmpty == true
            ? provider!.id
            : providerId,
      ) ??
      const [];
}
