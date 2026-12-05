import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'codex_models_service.dart';
import 'codex_official_provider.dart';

/// Model catalogs for Codex: the `/models` endpoint for API-key providers,
/// the CLI's own `debug models` catalog for account (OAuth) rows, then the
/// bundled static fallback.
final class CodexCatalogSource implements ModelCatalogSource {
  const CodexCatalogSource(this._modelsService, this._cliModelsService);

  final AgentApiModelCatalog? _modelsService;
  final CodexModelsService? _cliModelsService;

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    final live = provider?.apiKey.trim().isNotEmpty == true
        ? _modelsService?.modelIdsFor(
                providerId: provider?.id ?? providerId,
                provider: provider,
              ) ??
              const []
        : const <String>[];
    if (live.isNotEmpty) return live;
    // The CLI's bundled catalog describes the signed-in account; custom
    // OpenAI-compatible endpoints have their own model list.
    final canUseCliCatalog =
        provider == null || isOfficialCodexOAuthProvider(provider);
    if (canUseCliCatalog) {
      final fromCli =
          _cliModelsService?.modelIdsFor(providerId: providerId) ?? const [];
      if (fromCli.isNotEmpty) return fromCli;
    }
    // Official OAuth rows use `codex debug models` + its disk cache only; the
    // bundled table ages out as OpenAI ships new slugs.
    if (provider != null && isOfficialCodexOAuthProvider(provider)) {
      return const [];
    }
    return const [];
  }
}
