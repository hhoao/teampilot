import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';

void main() {
  test('all launchable CLIs expose Ctrl+C turn interrupt', () {
    final registry = AgentCatalog.instance;
    for (final tool in registry.launchable) {
      final cap = registry.capability<TerminalBehaviorCapability>(tool.id);
      expect(cap, isNotNull, reason: tool.id.value);
      expect(cap!.supportsTurnInterrupt, isTrue);
      expect(cap.interruptPlan.steps, ['\x03']);
    }
  });
}
