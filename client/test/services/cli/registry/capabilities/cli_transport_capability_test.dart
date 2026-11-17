import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/capabilities/cli_transport_capability.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

void main() {
  final registry = CliToolRegistry.builtIn();

  test('only dual-transport CLIs let the user choose', () {
    final choosable = {
      for (final cli in builtInAgentIds)
        if (registry
            .capability<CliTransportCapability>(cli)!
            .canChooseTransport)
          cli,
    };
    expect(choosable, {
      const AgentId('claude'),
      const AgentId('cursor'),
      const AgentId('codex'),
      const AgentId('opencode'),
    });
  });

  test('canChooseTransport equals pty && acp', () {
    for (final cli in builtInAgentIds) {
      final transport = registry.capability<CliTransportCapability>(cli)!;
      expect(
        transport.canChooseTransport,
        transport.supports(CliTransport.pty) &&
            transport.supports(CliTransport.acp),
        reason: 'cli=$cli',
      );
    }
  });
}
