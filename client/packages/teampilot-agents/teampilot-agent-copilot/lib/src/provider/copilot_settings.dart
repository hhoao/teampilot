import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Effort values Copilot accepts for `--effort` and `settings.json` `effortLevel`.
const copilotEffortLevels = <String>['low', 'medium', 'high', 'xhigh', 'max'];

/// Returns [raw] when it is a Copilot effort level, otherwise empty.
String copilotEffort(String raw) {
  final value = raw.trim().toLowerCase();
  return copilotEffortLevels.contains(value) ? value : '';
}

/// `settings.json` body for one seat. Empty fields are omitted.
Map<String, Object?> copilotSettingsDocument({
  required String model,
  required String effort,
}) {
  final settings = <String, Object?>{};
  final selected = model.trim();
  if (selected.isNotEmpty) settings['model'] = selected;
  final level = copilotEffort(effort);
  if (level.isNotEmpty) settings['effortLevel'] = level;
  return settings;
}

const copilotDisabledProvidersDocument = <String, Object?>{
  'providers': <Object?>[],
  'models': <Object?>[],
};

Map<String, Object?> mergeCopilotSettings(
  Map<String, Object?> existing,
  Map<String, Object?> next,
) {
  final merged = Map<String, Object?>.of(existing);
  merged.remove('model');
  merged.remove('effortLevel');
  merged.addAll(next);
  return merged;
}

/// BYOK `providers.json` for one OpenAI-compatible provider row.
///
/// Copilot selects these models as `teampilot/<id>`.
Map<String, Object?>? copilotByokDocument(AppProviderConfig provider) {
  if (provider.isOfficial) return null;
  final apiKey = provider.apiKey.trim();
  final baseUrl = provider.baseUrl.trim();
  if (apiKey.isEmpty || baseUrl.isEmpty) return null;
  final models = <String>[];
  final rawModels = provider.config['models'];
  if (rawModels is Map) {
    for (final entry in rawModels.entries) {
      final value = entry.value;
      final id = value is Map
          ? (value['model']?.toString() ?? entry.key.toString())
          : entry.key.toString();
      final trimmed = id.trim();
      if (trimmed.isNotEmpty) models.add(trimmed);
    }
  }
  return {
    'providers': [
      {
        'name': 'teampilot',
        'type': 'openai',
        'baseUrl': baseUrl,
        'apiKey': apiKey,
      },
    ],
    if (models.isNotEmpty)
      'models': [
        for (final id in models) {'id': id, 'provider': 'teampilot'},
      ],
  };
}

/// Model id written for [provider]. BYOK models are `teampilot/<id>`.
String copilotLaunchModel({
  required String model,
  required AppProviderConfig? provider,
}) {
  final selected = model.trim();
  if (selected.isEmpty || provider == null || provider.isOfficial) {
    return selected;
  }
  if (copilotByokDocument(provider) == null) return selected;
  if (selected.startsWith('teampilot/')) return selected;
  return 'teampilot/$selected';
}
