import 'package:teampilot/models/agent_identity.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/pages/usage/usage_format.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot/widgets/cli/cli_brand_icon.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// A deliberately divergent `'qoder-cn'` definition. Every value differs
/// from both the real qoder-cn definition AND the deleted fallback switch
/// ('qoder' / 'Qoder CN' / 0xFF6B4FF). This is a PERSISTENT gate: if a
/// future change makes the 3 presentation functions stop consulting the
/// registry (e.g. re-adds an equivalent `switch (cli)` or hardcodes the
/// constants), these assertions FAIL. Registered in its own isolate via
/// the test seam, so it never collides with `registerAllAgents`' 11 ids.
final class _SentinelAgentDefinition implements AgentDefinition {
  const _SentinelAgentDefinition();

  @override
  AgentId get id => const AgentId('qoder-cn');

  @override
  Iterable<AgentCapability> get capabilities => const [];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Sentinel',
    icon: 'sentinel.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'sentinel',
    usageColor: 0xFF000001,
  );

  @override
  AgentUiFactory get ui => const _SentinelUiFactory();
}

final class _SentinelUiFactory implements AgentUiFactory {
  const _SentinelUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async => false;
}

void main() {
  setUpAll(() {
    AppAgentRegistry.instance.configureForTestWithDefinitions(const [
      _SentinelAgentDefinition(),
    ]);
  });

  test('divergent AgentMetadata proves the registry is the source', () {
    expect(cliBrandIconKey(CliTool.qoderCn), 'sentinel');
    expect(usageCliLabel(CliTool.qoderCn.agentId), 'Sentinel');
    expect(usageCliColor(CliTool.qoderCn.agentId), const Color(0xFF000001));
  });
}
