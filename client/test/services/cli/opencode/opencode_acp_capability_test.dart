import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('only OpenCode declares an agent-status ACP environment', () {
    for (final cli in builtInAgentIds) {
      if (cli == const AgentId('opencode')) continue;
      final acp = AgentCatalog.instance.capability<AcpCapability>(cli);
      expect(acp?.agentStatusEnvironment ?? const {}, isEmpty, reason: '$cli');
    }
  });
}
