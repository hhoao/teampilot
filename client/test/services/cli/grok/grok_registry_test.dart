import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';
import '../../../support/test_agent_catalog.dart';

void main() {
  test('grok registers every required capability', () {
    final registry = TestAgentCatalog();
    registerBuiltInCliTools(registry);
    final def = registry.tryGet(const AgentId('grok'));
    expect(def, isNotNull);
    expect(def!.isLaunchSupported, isTrue);

    final exe = registry.capability<CliExecutableCapability>(
      const AgentId('grok'),
    )!;
    expect(exe.defaultExecutableName, 'grok');
    expect(exe.supportsInstaller, isTrue);

    final acp = registry.capability<AcpCapability>(const AgentId('grok'))!;
    expect(acp.launchArgCandidates('/usr/bin/grok'), [
      ['/usr/bin/grok', 'agent', 'stdio'],
    ]);
    expect(
      acp.buildEnvironment(
        sessionToolDir: '/runtime/grok',
        workingDirectory: '/work',
      ),
      {'GROK_HOME': '/runtime/grok', 'GROK_DISABLE_AUTOUPDATER': '1'},
    );

    expect(
      registry.supportsProtocol(const AgentId('grok'), AgentProtocol.acp),
      isTrue,
    );
    expect(
      registry.supportsProtocol(const AgentId('grok'), AgentProtocol.tui),
      isFalse,
    );
    expect(registry.launchesAcpOnly(const AgentId('grok')), isTrue);
    expect(registry.supportsPtyFallback(const AgentId('grok')), isFalse);
    expect(registry.supportsNativeTeam(const AgentId('grok')), isFalse);
    expect(registry.supportsMemberAgentPreset(const AgentId('grok')), isFalse);
    expect(
      registry.capability<AcpUsageLogCapability>(const AgentId('grok')),
      isNotNull,
    );
    expect(
      registry.capability<HeadlessCapability>(const AgentId('grok')),
      isNotNull,
    );
  });

  test('grok provider presets expose the official xAI row', () {
    final registry = TestAgentCatalog();
    registerBuiltInCliTools(registry);
    final provider =
        registry.capability<ProviderCapability>(const AgentId('grok'))!
            as CatalogModelCapability;
    expect(provider.defaultOfficialProviderId, 'xai');
    final preset = provider.presets.single;
    expect(preset.id, 'xai');
    expect(preset.template.isOfficial, isTrue);
    expect(preset.template.defaultModel, 'grok-4.7');
    expect(provider.defaultApiKeyField(), 'api_key');
  });

  test('grok plugin supports the expected components', () {
    final registry = TestAgentCatalog();
    registerBuiltInCliTools(registry);
    final plugin = registry.capability<PluginCapability>(
      const AgentId('grok'),
    )!;
    expect(plugin.runtimeOwnership, PluginRuntimeOwnership.teamPilot);
    expect(plugin.memberPluginsSubpath, ['plugins']);
    expect(plugin.supported, {
      PluginComponentKind.skills,
      PluginComponentKind.agents,
      PluginComponentKind.commands,
      PluginComponentKind.hooks,
      PluginComponentKind.mcp,
    });
  });
}
