import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'cursor_agent_models_service.dart';

/// Live `cursor-agent models` catalog (cached per provider account).
final class CursorAgentCatalogSource implements ModelCatalogSource {
  const CursorAgentCatalogSource(this._modelsService);

  final CursorAgentModelsService? _modelsService;

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) => _modelsService?.modelIdsFor(providerId: providerId) ?? const [];
}
