import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/session/acp/acp_launch_wiring.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import '../../../support/test_agent_catalog.dart';

void main() {
  test('opencode registers AcpCapability that spawns opencode acp', () {
    final registry = TestAgentCatalog();
    registerBuiltInCliTools(registry);
    final cap = registry.capability<AcpCapability>(const AgentId('opencode'));
    expect(cap, isA<OpencodeAcpCapability>());
    expect(cap!.agentExecutable('/usr/bin/opencode'), '/usr/bin/opencode');
    expect(cap.launchArgCandidates('/usr/bin/opencode'), [
      ['/usr/bin/opencode', 'acp'],
    ]);
    expect(cap.authenticateMethodId, isNull);
    expect(capabilityToPlan(cap)!.authenticateMethodId, isNull);
    expect(capabilityToPlan(cap)!.forwardSessionNewMcpServers, isFalse);
  });
}
