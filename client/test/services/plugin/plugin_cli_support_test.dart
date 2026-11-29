import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/plugin/plugin_cli_support.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  const hooksOnly = PluginCapabilities(
    hooks: [PluginHook(event: 'Stop', matcher: '.*')],
  );

  const skillsAndCommands = PluginCapabilities(
    skills: [PluginSkillRef(name: 's1')],
    commands: [PluginCommand(name: 'cmd')],
  );

  test('hooks-only plugin is not applicable on opencode', () {
    final status = analyzePluginCliSupport(
      registry: AgentCatalog.instance,
      capabilities: hooksOnly,
      tool: const AgentId('opencode'),
    );
    expect(status.level, PluginCliSupportLevel.notApplicable);
    expect(status.dropped, {PluginComponentKind.hooks});
  });

  test('hooks-only plugin is fully supported on claude', () {
    final status = analyzePluginCliSupport(
      registry: AgentCatalog.instance,
      capabilities: hooksOnly,
      tool: const AgentId('claude'),
    );
    expect(status.level, PluginCliSupportLevel.fullySupported);
    expect(status.dropped, isEmpty);
  });

  test('skills+commands partially supported on codex drops commands', () {
    final status = analyzePluginCliSupport(
      registry: AgentCatalog.instance,
      capabilities: skillsAndCommands,
      tool: const AgentId('codex'),
    );
    expect(status.level, PluginCliSupportLevel.partiallySupported);
    expect(status.dropped, {PluginComponentKind.commands});
  });

  test('empty capabilities yields not applicable', () {
    final status = analyzePluginCliSupport(
      registry: AgentCatalog.instance,
      capabilities: const PluginCapabilities(),
      tool: const AgentId('claude'),
    );
    expect(status.level, PluginCliSupportLevel.notApplicable);
  });
}
