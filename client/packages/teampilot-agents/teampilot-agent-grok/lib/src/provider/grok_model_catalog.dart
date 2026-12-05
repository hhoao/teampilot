import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Grok's model list comes from the CLI's ACP `configOptions` at session time;
/// there is no bundled fallback catalog.
final class GrokCatalogSource implements ModelCatalogSource {
  const GrokCatalogSource();

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) => const [];
}
