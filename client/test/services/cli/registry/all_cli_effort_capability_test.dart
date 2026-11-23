import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/registry/capabilities/provider_capability.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot/services/cli/flashskyai/capabilities/provider.dart';
import 'package:teampilot/services/cli/codex/capabilities/provider.dart';
import 'package:teampilot/services/cli/opencode/capabilities/provider.dart';

void main() {
  test('built-in registry registers effort on CLIs that support it', () {
    final registry = CliToolRegistry.builtIn();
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

  test('FlashskyaiEffortCapability mirrors Claude placement', () {
    const capability = FlashskyaiProviderCapability();
    expect(capability.teamPickerPlacement(), EffortPickerPlacement.team);
    expect(capability.memberPickerPlacement(), EffortPickerPlacement.member);
    expect(capability.isApplicable(model: 'sonnet'), isTrue);
  });
}
