import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('registry wiring all launch CLIs expose PromptCapability', () {
    final registry = AgentCatalog.instance;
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
