import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/pages/usage/usage_format.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot/widgets/cli/cli_brand_icon.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// A deliberately divergent agent, registered under a real [CliTool.value] id
/// (`'qoder-cn'`). Every metadata value differs from the fallback switch's
/// value, so the gate assertions below can pass ONLY if the host actually
/// consults `AppAgentRegistry.metadata`. `'qoder-cn'` is also the one
/// [CliTool] whose `value` differs from its enum `name` (`qoderCn`), so this
/// additionally guards against the host passing `cli.name` instead of
/// `cli.value` to the registry.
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
  // The registry is owned by the seam: configureForTestWithDefinitions
  // registers ONLY the divergent 'qoder-cn' sentinel, so it cannot collide
  // with the 11 built-in ids that registerAllAgents would add (Task 1 now
  // ships a real 'qoder-cn' package). `package:test` loads each test FILE in
  // its own isolate, so this registration cannot leak into `test/pages/usage`
  // (whose files see a fresh, empty AppAgentRegistry.instance and fall back to
  // the switch). claude / grok still resolve via the fallback switch because
  // Task 1 does not delete them. All three tests share the same stable
  // registry state, so test order is irrelevant.
  setUpAll(() {
    AppAgentRegistry.instance.configureForTestWithDefinitions(const [
      _SentinelAgentDefinition(),
    ]);
  });

  test('cliBrandIconKey reads the agent metadata', () {
    expect(cliBrandIconKey(CliTool.claude), 'claude');
    expect(usageCliLabel(CliTool.claude), 'Claude Code');
    expect(usageCliColor(CliTool.claude), const Color(0xFFD97757));
  });

  // The regression gate: these values exist ONLY in the divergent
  // AgentMetadata. Removing any of the three metadata-first lookups (or
  // swapping `cli.value` -> `cli.name`) makes this test FAIL, because the
  // fallback switch would return 'qoder' / 'Qoder CN' / 0xFF6B4EFF instead.
  test('divergent AgentMetadata is used instead of the fallback switch', () {
    expect(cliBrandIconKey(CliTool.qoderCn), 'sentinel');
    expect(usageCliLabel(CliTool.qoderCn), 'Sentinel');
    expect(usageCliColor(CliTool.qoderCn), const Color(0xFF000001));
  });

  test('non-migrated CLIs fall back to the original switch', () {
    // grok / qoder are unregistered => metadata() is null => original switch.
    // qoderCn is intentionally NOT asserted here: it is the divergent id.
    expect(cliBrandIconKey(CliTool.grok), 'grok');
    expect(cliBrandIconKey(CliTool.qoder), 'qoder');
    expect(usageCliLabel(CliTool.grok), 'Grok');
    expect(usageCliLabel(CliTool.qoder), 'Qoder');
    expect(usageCliColor(CliTool.grok), const Color(0xFF111111));
    expect(usageCliColor(CliTool.qoder), const Color(0xFF6B4EFF));
  });
}
