import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/pages/usage/usage_format.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot/widgets/cli/cli_brand_icon.dart';

void main() {
  setUp(() {
    AppAgentRegistry.instance.configureForTestWithNoopPorts();
  });

  test('cliBrandIconKey reads the agent metadata', () {
    expect(cliBrandIconKey(CliTool.claude), 'claude');
    expect(usageCliLabel(CliTool.claude), 'Claude Code');
    expect(usageCliColor(CliTool.claude), const Color(0xFFD97757));
  });

  test('non-migrated CLIs fall back to the original switch', () {
    expect(cliBrandIconKey(CliTool.grok), 'grok');
    expect(cliBrandIconKey(CliTool.qoderCn), 'qoder');
    expect(usageCliLabel(CliTool.grok), 'Grok');
    expect(usageCliLabel(CliTool.qoderCn), 'Qoder CN');
    expect(usageCliColor(CliTool.grok), const Color(0xFF111111));
    expect(usageCliColor(CliTool.qoderCn), const Color(0xFF6B4EFF));
  });
}
