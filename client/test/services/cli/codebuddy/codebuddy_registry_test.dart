import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';
import '../../../support/test_agent_catalog.dart';

void main() {
  test('codebuddy registers all required capabilities on the built-in '
      'registry', () {
    // registerBuiltInCliTools asserts every AgentIdentityRef registers Provider /
    // MemberConfigInspection / CliSession / TeamBehavior / CliExecutable /
    // TerminalBehavior / Plugin / ChatInteraction / RuntimeEvent — reaching
    // the expects below means they passed.
    final registry = TestAgentCatalog();
    registerBuiltInCliTools(registry);
    final def = registry.tryGet(const AgentId('codebuddy'));
    expect(def, isNotNull, reason: 'codebuddy must be registered');
    expect(def!.isLaunchSupported, isTrue);

    final exe = registry.capability<CliExecutableCapability>(
      const AgentId('codebuddy'),
    );
    expect(exe, isNotNull);
    expect(exe!.defaultExecutableName, 'codebuddy');
    expect(exe.supportsInstaller, isTrue);

    expect(
      registry.capability<AcpCapability>(const AgentId('codebuddy')),
      isNotNull,
      reason: 'ACP is the only launch mode',
    );
    expect(
      registry.supportsProtocol(const AgentId('codebuddy'), AgentProtocol.acp),
      isTrue,
      reason: 'session create infers ACP for ACP-only CLIs',
    );
    expect(
      registry.supportsProtocol(const AgentId('codebuddy'), AgentProtocol.tui),
      isFalse,
    );
    expect(registry.launchesAcpOnly(const AgentId('codebuddy')), isTrue);
    expect(
      registry.capability<HeadlessCapability>(const AgentId('codebuddy')),
      isNotNull,
    );
    expect(
      registry.capability<McpCapability>(const AgentId('codebuddy')),
      isNotNull,
    );

    final acpSettings = registry.capability<AcpSettingsCapability>(
      const AgentId('codebuddy'),
    );
    expect(acpSettings, isNotNull);
    expect(acpSettings!.usesSeparateAdapter, isFalse);
  });

  test('codebuddy stays out of native-team and member-agent-preset sets', () {
    final registry = TestAgentCatalog();
    registerBuiltInCliTools(registry);
    expect(registry.supportsNativeTeam(const AgentId('codebuddy')), isFalse);
    expect(
      registry.supportsMemberAgentPreset(const AgentId('codebuddy')),
      isFalse,
    );
  });
}
