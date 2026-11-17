import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/capabilities/prompt_capability.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('registry wiring all launch CLIs expose PromptCapability', () {
    final registry = CliToolRegistry.builtIn();
    final launchClis = {
      const AgentId('claude'),
      const AgentId('flashskyai'),
      const AgentId('codex'),
      const AgentId('opencode'),
      const AgentId('cursor'),
    };
    for (final cli in launchClis) {
      expect(
        registry.capability<PromptCapability>(cli),
        isNotNull,
        reason: '$cli must expose PromptCapability',
      );
    }
  });
}
