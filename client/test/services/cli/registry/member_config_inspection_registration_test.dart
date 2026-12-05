import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/member_config/member_config_inspection_capability.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

void main() {
  test('every CLI registers a MemberConfigInspectionCapability', () {
    final registry = AgentCatalog.instance;
    for (final cli in builtInAgentIds) {
      expect(
        registry.capability<MemberConfigInspectionCapability>(cli),
        isNotNull,
        reason: 'missing inspection capability for ${cli.value}',
      );
    }
  });
}
