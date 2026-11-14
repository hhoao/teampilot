import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot/widgets/cli/cli_brand_icon.dart';

/// Completeness gate for the identity-keyed fallback icon table. The table is
/// keyed by `AgentId.value`, so exhaustiveness is no longer enforced by the
/// compiler; this test is what keeps a newly registered agent from silently
/// falling back to the generic terminal icon.
void main() {
  setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts());

  test('every registered agent declares a fallback icon', () {
    final ids = AppAgentRegistry.instance.registry.all
        .map((d) => d.id.value)
        .toList();
    expect(ids, hasLength(11));
    for (final id in ids) {
      expect(
        agentFallbackIcon(id),
        isNotNull,
        reason: 'agent "$id" has no entry in _agentFallbackIcons',
      );
    }
  });

  test('cliToolIconData resolves every CliTool through the table', () {
    for (final cli in CliTool.values) {
      expect(
        cliToolIconData(cli),
        agentFallbackIcon(cli.value),
        reason: '${cli.value} icon mismatch',
      );
    }
  });

  test('unknown identities fall back to the generic terminal icon', () {
    expect(agentFallbackIcon('no-such-agent'), isNull);
  });
}
