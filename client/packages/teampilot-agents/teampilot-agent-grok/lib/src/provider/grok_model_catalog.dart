import 'package:teampilot_agent_api/teampilot_agent_api.dart';

abstract final class GrokModelCatalog {
  const GrokModelCatalog._();

  /// Static fallback because `grok agent` advertises the live model list via
  /// ACP `configOptions`; offline / unauthenticated rows still need a picker.
  static const knownModels = <String>[
    'grok-4.7',
    'grok-4.6',
    'grok-4.5',
    'grok-4',
    'grok-code-fast-1',
  ];

  static const displayNames = <String, String>{
    'grok-4.7': 'Grok 4.7',
    'grok-4.6': 'Grok 4.6',
    'grok-4.5': 'Grok 4.5',
    'grok-4': 'Grok 4',
    'grok-code-fast-1': 'Grok Code Fast 1',
  };

  static List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) => knownModels;
}

final class GrokCatalogSource implements ModelCatalogSource {
  const GrokCatalogSource();

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) => GrokModelCatalog.modelsFor(provider: provider, providerId: providerId);
}
