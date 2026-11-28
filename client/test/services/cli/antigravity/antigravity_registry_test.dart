import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';
import '../../../support/test_agent_catalog.dart';

void main() {
  test('antigravity registers the ACP vertical slice plus headless', () {
    final registry = TestAgentCatalog();
    registerBuiltInCliTools(registry);

    final def = registry.tryGet(const AgentId('antigravity'));
    expect(def, isNotNull, reason: 'antigravity must be registered');
    expect(def!.isLaunchSupported, isTrue);

    final exe = registry.capability<CliExecutableCapability>(
      const AgentId('antigravity'),
    );
    expect(exe, isNotNull);
    expect(exe!.defaultExecutableName, 'agy');
    expect(exe.supportsInstaller, isTrue);

    expect(
      registry.capability<AcpCapability>(const AgentId('antigravity')),
      isNotNull,
      reason: 'ACP is the only launch mode',
    );
    expect(
      registry.capability<HeadlessCapability>(const AgentId('antigravity')),
      isNotNull,
      reason: 'agy -p one-shot runs are supported',
    );
    expect(
      registry.capability<McpCapability>(const AgentId('antigravity')),
      isNotNull,
    );

    final acpSettings = registry.capability<AcpSettingsCapability>(
      const AgentId('antigravity'),
    );
    expect(acpSettings, isNotNull);
    expect(acpSettings!.usesSeparateAdapter, isTrue);
    expect(acpSettings.adapterExecutableName, isNotNull);

    expect(
      registry.supportsProtocol(
        const AgentId('antigravity'),
        AgentProtocol.acp,
      ),
      isTrue,
    );
    expect(
      registry.supportsProtocol(
        const AgentId('antigravity'),
        AgentProtocol.tui,
      ),
      isFalse,
    );
    expect(registry.launchesAcpOnly(const AgentId('antigravity')), isTrue);
    expect(registry.supportsPtyFallback(const AgentId('antigravity')), isFalse);
  });

  test('antigravity stays out of native-team and member-agent-preset sets', () {
    final registry = TestAgentCatalog();
    registerBuiltInCliTools(registry);
    expect(registry.supportsNativeTeam(const AgentId('antigravity')), isFalse);
    expect(
      registry.supportsMemberAgentPreset(const AgentId('antigravity')),
      isFalse,
    );
  });
}
