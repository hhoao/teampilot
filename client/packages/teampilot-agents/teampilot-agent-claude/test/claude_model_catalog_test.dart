import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';

void main() {
  test('official catalog exposes CLI aliases only', () {
    const official = AppProviderConfig(
      id: 'claude-official',
      cli: AgentId('claude'),
      name: 'Claude Official',
      category: AppProviderCategory.official,
      isOfficial: true,
      config: {'env': {}},
    );

    final models = ClaudeModelCatalog.knownModelsForProvider(official);
    expect(models, contains('sonnet'));
    expect(models, contains('opus'));
  });

  test('proxy provider has no built-in catalog', () {
    const proxy = AppProviderConfig(
      id: 'custom-proxy',
      cli: AgentId('claude'),
      name: 'Proxy',
    );

    expect(ClaudeModelCatalog.knownModelsForProvider(proxy), isEmpty);
  });

  test('official row does not fall back to the stale static catalog', () {
    const official = AppProviderConfig(
      id: 'claude-official',
      cli: AgentId('claude'),
      name: 'Claude Official',
      category: AppProviderCategory.official,
      isOfficial: true,
      config: {'env': {}},
    );
    final capability = ClaudeProviderHost();

    expect(
      capability.modelCandidates(
        provider: official,
        providerId: official.id,
        currentModel: '',
      ),
      isEmpty,
    );
  });
}
