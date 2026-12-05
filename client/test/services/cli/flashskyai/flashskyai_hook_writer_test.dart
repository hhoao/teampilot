import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

void main() {
  test('FlashskyAI registry uses its target-specific hook capability', () {
    expect(
      AgentCatalog.instance.capability<HookCapability>(
        const AgentId('flashskyai'),
      ),
      isA<FlashskyaiHookWriter>(),
    );
  });
}
