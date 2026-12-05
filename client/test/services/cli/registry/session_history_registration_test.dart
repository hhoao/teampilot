import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

void main() {
  test('every launch-supported tool exposes AiHistoryCapability', () {
    final registry = AgentCatalog.instance;
    for (final tool in builtInAgentIds) {
      final def = registry.tryGet(tool);
      expect(def, isNotNull, reason: '$tool missing from built-in registry');
      if (!def!.isLaunchSupported) continue;
      final cap = registry.capability<AiHistoryCapability>(tool);
      expect(cap, isNotNull, reason: '$tool missing AiHistoryCapability');
      expect(cap!.adapter.id, isNotEmpty);
    }
  });
}
