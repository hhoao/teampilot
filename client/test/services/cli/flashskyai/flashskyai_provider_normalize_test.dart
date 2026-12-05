import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  final registry = AgentCatalog.instance;

  test('other CLIs leave config untouched', () {
    for (final cli in builtInAgentIds) {
      if (cli == const AgentId('flashskyai')) continue;
      final cap = registry.capability<ProviderCapability>(cli)!;
      const config = {'a': 1};
      expect(
        identical(cap.normalizeConfig(providerId: 'p', config: config), config),
        isTrue,
        reason: '$cli',
      );
    }
  });
}
