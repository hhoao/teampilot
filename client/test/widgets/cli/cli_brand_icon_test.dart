import 'package:teampilot/models/agent_identity.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/pages/usage/usage_format.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot/widgets/cli/cli_brand_icon.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

void main() {
  setUpAll(() {
    AppAgentRegistry.instance.configureForTestWithNoopPorts();
  });

  test('all 11 CLIs resolve presentation through the registry', () {
    for (final cli in builtInAgentIds) {
      final m = AppAgentRegistry.instance.metadata(cli.value);
      expect(m, isNotNull, reason: '${cli.value} missing from registry');
      expect(cliBrandIconKey(cli), m!.iconKey, reason: '${cli.value} iconKey');
      expect(
        usageCliLabel(cli.agentId),
        m.displayName,
        reason: '${cli.value} label',
      );
      expect(
        usageCliColor(cli.agentId),
        Color(m.usageColor!),
        reason: '${cli.value} color',
      );
    }
  });
}
