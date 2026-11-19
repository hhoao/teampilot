import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

/// Built-in CodeBuddy provider templates.
///
/// The official row uses the CLI's own machine login (no API key).
/// Custom rows target an OpenAI-compatible `/chat/completions` endpoint, which
/// is the only protocol `models.json` supports.
abstract final class CodebuddyProviderPresets {
  const CodebuddyProviderPresets._();

  static const all = <AppProviderPreset>[
    AppProviderPreset(
      id: 'codebuddy',
      label: 'CodeBuddy',
      template: AppProviderConfig(
        id: 'codebuddy',
        cli: AgentId('codebuddy'),
        name: 'CodeBuddy',
        websiteUrl: 'https://www.codebuddy.ai',
        category: AppProviderCategory.official,
        isOfficial: true,
        apiKeyField: 'api_key',
        defaultModel: 'hy3',
        icon: 'codebuddy',
        notes:
            'Isolated login: Sign in opens a CodeBuddy login terminal that '
            'does not touch your global CLI account.',
      ),
    ),
    AppProviderPreset(
      id: 'openai-compatible',
      label: 'OpenAI-compatible',
      template: AppProviderConfig(
        id: 'openai-compatible',
        cli: AgentId('codebuddy'),
        name: 'OpenAI-compatible',
        category: AppProviderCategory.custom,
        apiKeyField: 'api_key',
        baseUrl: 'https://api.openai.com/v1',
        defaultModel: 'gpt-5',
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
