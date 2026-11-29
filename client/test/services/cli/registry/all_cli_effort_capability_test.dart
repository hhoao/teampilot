import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';

void main() {
  test('built-in registry registers effort on CLIs that support it', () {
    final registry = AgentCatalog.instance;
    final withEffort = {
      const AgentId('claude'),
      const AgentId('codex'),
      const AgentId('opencode'),
      const AgentId('flashskyai'),
    };
    for (final tool in withEffort) {
      expect(
        registry.capability<ProviderCapability>(tool),
        isNotNull,
        reason: tool.value,
      );
    }
    final cursor = registry.capability<ProviderCapability>(
      const AgentId('cursor'),
    )!;
    expect(cursor.teamPickerPlacement(), EffortPickerPlacement.hidden);
    expect(cursor.memberPickerPlacement(), EffortPickerPlacement.hidden);
    expect(cursor.isApplicable(model: 'gpt-5'), isFalse);
  });

  test('CodexEffortCapability uses provider placement', () {
    final capability = CodexProviderCapability();
    const provider = AppProviderConfig(
      id: 'p1',
      cli: AgentId('codex'),
      name: 'P',
      defaultModel: 'gpt-5',
    );
    expect(
      capability.providerPickerPlacement(provider),
      EffortPickerPlacement.provider,
    );
  });

  test('OpencodeEffortCapability uses provider placement', () {
    const capability = OpencodeProviderCapability();
    const provider = AppProviderConfig(
      id: 'p1',
      cli: AgentId('opencode'),
      name: 'P',
      defaultModel: 'gpt-5',
    );
    expect(
      capability.providerPickerPlacement(provider),
      EffortPickerPlacement.provider,
    );
    expect(capability.teamPickerPlacement(), EffortPickerPlacement.hidden);
    expect(capability.isApplicable(model: 'gpt-5'), isTrue);
    expect(capability.isApplicable(model: 'gpt-4o'), isFalse);
  });

  test('mergeOpencodeReasoningEffort writes model-scoped options', () {
    const provider = AppProviderConfig(
      id: 'anthropic',
      cli: AgentId('opencode'),
      name: 'Anthropic',
      defaultModel: 'claude-sonnet-4-20250514',
    );
    final merged = mergeOpencodeReasoningEffort(
      const {},
      provider,
      'high',
      memberModel: 'claude-sonnet-4-20250514',
    );
    final providerEntry = (merged['providers'] as Map)['anthropic'] as Map;
    final modelEntry =
        (providerEntry['models'] as Map)['claude-sonnet-4-20250514'] as Map;
    final options = modelEntry['settings'] as Map;
    expect(options['reasoningEffort'], 'high');
  });

  test('mergeOpencodeContextWindow writes model scoped limit.context', () {
    const provider = AppProviderConfig(
      id: 'anthropic',
      cli: const AgentId('opencode'),
      name: 'Anthropic',
      defaultModel: 'claude-sonnet-4-20250514',
    );
    final merged = mergeOpencodeContextWindow(
      const {},
      provider,
      200000,
      memberModel: 'claude-sonnet-4-20250514',
    );
    final providerEntry = (merged['providers'] as Map)['anthropic'] as Map;
    final modelEntry =
        (providerEntry['models'] as Map)['claude-sonnet-4-20250514'] as Map;
    expect((modelEntry['limit'] as Map)['context'], 200000);
  });

  test('mergeOpencodeContextWindow preserves other limit keys', () {
    const provider = AppProviderConfig(
      id: 'anthropic',
      cli: const AgentId('opencode'),
      name: 'Anthropic',
      defaultModel: 'm',
    );
    final existing = {
      'providers': {
        'anthropic': {
          'models': {
            'm': {
              'limit': {'output': 8192},
            },
          },
        },
      },
    };
    final merged = mergeOpencodeContextWindow(
      existing,
      provider,
      128000,
      memberModel: 'm',
    );
    final limit =
        (((merged['providers'] as Map)['anthropic'] as Map)['models']
                as Map)['m']['limit']
            as Map;
    expect(limit['context'], 128000);
    expect(limit['output'], 8192);
  });

  test('FlashskyaiEffortCapability mirrors Claude placement', () {
    const capability = FlashskyaiProviderCapability();
    expect(capability.teamPickerPlacement(), EffortPickerPlacement.team);
    expect(capability.memberPickerPlacement(), EffortPickerPlacement.member);
    expect(capability.isApplicable(model: 'sonnet'), isTrue);
  });
}
