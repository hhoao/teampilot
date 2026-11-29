import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/hook/hook_event_capability.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../../support/test_agent_catalog.dart';

void main() {
  test('userPromptSubmit is approximate; tool events are exact', () {
    expect(
      HookEventCapability.support(
        HookEvent.userPromptSubmit,
        AgentId('antigravity'),
        registry: AgentCatalog.instance,
      ).approximate,
      isTrue,
    );
    expect(
      HookEventCapability.support(
        HookEvent.preToolUse,
        AgentId('antigravity'),
        registry: AgentCatalog.instance,
      ).approximate,
      isFalse,
    );
  });

  test('registers the hook writer capability on the tool', () {
    final registry = TestAgentCatalog();
    registerBuiltInCliTools(registry);
    expect(
      registry.capability<HookCapability>(const AgentId('antigravity')),
      isA<AntigravityHookWriter>(),
    );
  });
}
