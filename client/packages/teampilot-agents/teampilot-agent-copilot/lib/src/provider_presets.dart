import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

/// Built-in Copilot provider templates.
///
/// The official row uses the CLI's GitHub login (OS credential store, or
/// `COPILOT_GITHUB_TOKEN` / `GH_TOKEN` / `GITHUB_TOKEN`). The custom row is an
/// OpenAI-compatible BYOK provider written to `providers.json`.
abstract final class CopilotProviderPresets {
  const CopilotProviderPresets._();

  static const all = <AppProviderPreset>[
    AppProviderPreset(
      id: 'github',
      label: 'GitHub Copilot',
      template: AppProviderConfig(
        id: 'github',
        cli: AgentId('copilot'),
        name: 'GitHub Copilot',
        websiteUrl: 'https://github.com/features/copilot',
        category: AppProviderCategory.official,
        isOfficial: true,
        defaultModel: 'gpt-5.3-codex',
        icon: 'copilot',
        notes:
            'Uses the Copilot CLI login on this machine. Sign in with '
            '`copilot login`, or set COPILOT_GITHUB_TOKEN.',
      ),
    ),
    AppProviderPreset(
      id: 'openai-compatible',
      label: 'OpenAI-compatible',
      template: AppProviderConfig(
        id: 'openai-compatible',
        cli: AgentId('copilot'),
        name: 'OpenAI-compatible',
        category: AppProviderCategory.custom,
        apiKeyField: 'api_key',
        baseUrl: 'https://api.openai.com/v1',
        icon: 'copilot',
        notes:
            'BYOK provider written to the seat\'s providers.json. '
            'The model id is sent as teampilot/<model>.',
      ),
    ),
  ];

  static AppProviderPreset? byId(String id) {
    for (final preset in all) {
      if (preset.id == id) return preset;
    }
    return null;
  }
}
