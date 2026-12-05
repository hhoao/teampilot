import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  const capability = ClaudeProviderCapability();

  test('API-key rows key by the normalized base URL', () {
    const provider = AppProviderConfig(
      id: 'p1',
      cli: AgentId('claude'),
      name: 'P1',
      baseUrl: 'https://x.com/v1',
      apiKey: 'k',
    );
    expect(
      capability.modelCatalogSourceKey(provider: provider, providerId: 'p1'),
      'api:https://x.com/v1/models',
    );
  });

  test('official rows stay per provider because the token is account-bound', () {
    const provider = AppProviderConfig(
      id: 'claude-official',
      cli: AgentId('claude'),
      name: 'Claude',
      isOfficial: true,
      category: AppProviderCategory.official,
    );
    expect(
      capability.modelCatalogSourceKey(
        provider: provider,
        providerId: 'claude-official',
      ),
      'claude-official',
    );
  });
}
