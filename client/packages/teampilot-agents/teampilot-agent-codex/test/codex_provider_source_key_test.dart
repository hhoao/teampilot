import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  const capability = CodexProviderCapability();

  test('consumes the per-model context-window override', () {
    expect(capability, isA<ModelContextWindowCapability>());
    expect(capability.supportsContextWindowOverride, isTrue);
    expect(
      capability.reportedContextWindow(
        providerId: 'p1',
        modelId: 'gpt-5',
      ),
      isNull,
    );
  });

  test('API-key rows key by the normalized base URL', () {
    const provider = AppProviderConfig(
      id: 'p1',
      cli: AgentId('codex'),
      name: 'P1',
      baseUrl: 'https://x.com/v1',
      apiKey: 'k',
    );
    expect(
      capability.modelCatalogSourceKey(provider: provider, providerId: 'p1'),
      'api:https://x.com/v1/models',
    );
  });

  test('official OAuth rows share the CLI source', () {
    const provider = AppProviderConfig(
      id: 'official',
      cli: AgentId('codex'),
      name: 'OpenAI',
      isOfficial: true,
      category: AppProviderCategory.official,
    );
    expect(
      capability.modelCatalogSourceKey(
        provider: provider,
        providerId: 'official',
      ),
      'codex-cli',
    );
  });

  test('custom rows without a key stay per provider', () {
    const provider = AppProviderConfig(
      id: 'custom',
      cli: AgentId('codex'),
      name: 'Custom',
    );
    expect(
      capability.modelCatalogSourceKey(provider: provider, providerId: 'custom'),
      'custom',
    );
  });
}
