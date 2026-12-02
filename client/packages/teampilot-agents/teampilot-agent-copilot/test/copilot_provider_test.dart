import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_copilot/src/provider/copilot_provider.dart';
import 'package:teampilot_agent_copilot/src/provider/copilot_settings.dart';
import 'package:teampilot_agent_copilot/src/provider_presets.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('effort accepts the five Copilot levels only', () {
    expect(copilotEffortLevels, ['low', 'medium', 'high', 'xhigh', 'max']);
    expect(copilotEffort(' HIGH '), 'high');
    expect(copilotEffort('turbo'), '');
  });

  test('settings.json omits empty model and effort', () {
    expect(copilotSettingsDocument(model: ' gpt-5.3-codex ', effort: 'max'), {
      'model': 'gpt-5.3-codex',
      'effortLevel': 'max',
    });
    expect(copilotSettingsDocument(model: ' ', effort: 'nope'), isEmpty);
  });

  test('BYOK document requires a key and base URL', () {
    const official = AppProviderConfig(
      id: 'github',
      cli: AgentId('copilot'),
      name: 'GitHub Copilot',
      isOfficial: true,
      apiKey: 'secret',
      baseUrl: 'https://example.test',
    );
    expect(copilotByokDocument(official), isNull);
    const incomplete = AppProviderConfig(
      id: 'openai-compatible',
      cli: AgentId('copilot'),
      name: 'OpenAI-compatible',
      apiKey: 'secret',
    );
    expect(copilotByokDocument(incomplete), isNull);
    const custom = AppProviderConfig(
      id: 'openai-compatible',
      cli: AgentId('copilot'),
      name: 'OpenAI-compatible',
      apiKey: 'secret',
      baseUrl: 'https://api.openai.com/v1',
      defaultModel: 'gpt-4.1',
    );
    expect(copilotByokDocument(custom), {
      'providers': [
        {
          'name': 'teampilot',
          'type': 'openai',
          'baseUrl': 'https://api.openai.com/v1',
          'apiKey': 'secret',
        },
      ],
      'models': [
        {'id': 'gpt-4.1', 'provider': 'teampilot'},
      ],
    });
  });

  test('launch model prefixes teampilot/ for BYOK only', () {
    const custom = AppProviderConfig(
      id: 'openai-compatible',
      cli: AgentId('copilot'),
      name: 'OpenAI-compatible',
      apiKey: 'secret',
      baseUrl: 'https://api.openai.com/v1',
      defaultModel: 'gpt-4.1',
    );
    expect(
      copilotLaunchModel(model: 'gpt-4.1', provider: custom),
      'teampilot/gpt-4.1',
    );
    expect(
      copilotLaunchModel(model: 'teampilot/gpt-4.1', provider: custom),
      'teampilot/gpt-4.1',
    );
    expect(
      copilotLaunchModel(model: 'gpt-5.3-codex', provider: null),
      'gpt-5.3-codex',
    );
  });

  test('presets are github and openai-compatible', () {
    expect(CopilotProviderPresets.all.map((preset) => preset.id), [
      'github',
      'openai-compatible',
    ]);
    final github = CopilotProviderPresets.byId('github')!;
    expect(github.template.isOfficial, isTrue);
    expect(github.template.defaultModel, 'gpt-5.3-codex');
    expect(github.template.cli, const AgentId('copilot'));
    expect(github.template.apiKey, isEmpty);
    final custom = CopilotProviderPresets.byId('openai-compatible')!;
    expect(custom.template.isOfficial, isFalse);
    expect(custom.template.baseUrl, 'https://api.openai.com/v1');
    expect(custom.template.apiKeyField, 'api_key');
    expect(CopilotProviderPresets.byId('missing'), isNull);
  });

  test('provider capability is the static catalog and binding', () {
    const cap = CopilotProviderCapability();
    expect(cap, isA<SessionHomeMaterializer>());
    expect(cap, isA<ManagedProviderCliBindingCapability>());
    expect(cap.catalogCli, const AgentId('copilot'));
    expect(cap.defaultOfficialProviderId, 'github');
    expect(cap.sharedRowId, isNull);
    expect(cap.supportsModelTiers, isFalse);
    expect(cap.hasModelPanel, isFalse);
    expect(cap.supportsDelegate, isFalse);
    expect(cap.supportsOAuthCredentials, isFalse);
    expect(
      cap.pickerMode(CopilotProviderPresets.byId('github')!.template),
      ProviderModelPickerMode.catalogWithCustomEntry,
    );
    expect(
      cap.catalogSources.single.modelsFor(provider: null, providerId: 'github'),
      ['gpt-5.3-codex', 'gpt-6-astra', 'claude-haiku-4.5', 'auto'],
    );
    final row = cap.rowTemplate(
      managedProviderId: 'row-1',
      managedProviderName: 'Work',
    );
    expect(row.id, 'row-1');
    expect(row.isOfficial, isTrue);
    expect(row.name, contains('Work'));
  });
}
