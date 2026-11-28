import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../../support/test_agent_catalog.dart';

void main() {
  test('registers sessionUsage on the Antigravity tool', () {
    final registry = TestAgentCatalog();
    registerBuiltInCliTools(registry);

    expect(
      registry.capability<SessionUsageCapability>(const AgentId('antigravity')),
      isNotNull,
    );
  });
}
