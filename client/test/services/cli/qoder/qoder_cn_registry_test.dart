import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot_common/agent_id.dart';
import '../../../support/test_agent_catalog.dart';

void main() {
  test('qoder-cn registers every required capability', () {
    final registry = TestAgentCatalog();
    registerBuiltInCliTools(registry);
    final def = registry.tryGet(const AgentId('qoder-cn'));
    expect(def, isNotNull);
    expect(def!.isLaunchSupported, isTrue);

    final exe = registry.capability<CliExecutableCapability>(
      const AgentId('qoder-cn'),
    )!;
    expect(exe.defaultExecutableName, 'qoderclicn');
    expect(exe.preferencesPathKey, 'qoder-cn');
    expect(exe.supportsInstaller, isTrue);
    // The CN install layout is only discoverable through these two: PATH never
    // exposes `qoderclicn`, and the versioned binary goes stale on upgrade.
    expect(
      registry.capability<CliLocalExecutableLocator>(const AgentId('qoder-cn')),
      isNotNull,
    );
    expect(
      registry.capability<CliPreferredLaunchExecutable>(
        const AgentId('qoder-cn'),
      ),
      isNotNull,
    );

    expect(
      registry.capability<AcpCapability>(const AgentId('qoder-cn')),
      isNotNull,
    );
    final acp = registry.capability<AcpCapability>(const AgentId('qoder-cn'))!;
    expect(
      acp.buildEnvironment(
        sessionToolDir: '/runtime/qoder-cn',
        workingDirectory: '/work',
      ),
      {
        'QODERCN_CONFIG_DIR': '/runtime/qoder-cn',
        'QODERCN_EXPOSE_TOKEN_USAGE': '1',
      },
    );
    expect(
      registry.capability<ProviderCapability>(const AgentId('qoder-cn')),
      isNotNull,
    );
    expect(
      registry.supportsProtocol(const AgentId('qoder-cn'), AgentProtocol.acp),
      isTrue,
    );
    expect(
      registry.supportsProtocol(const AgentId('qoder-cn'), AgentProtocol.tui),
      isFalse,
    );
    expect(registry.launchesAcpOnly(const AgentId('qoder-cn')), isTrue);
    expect(registry.supportsNativeTeam(const AgentId('qoder-cn')), isFalse);
    expect(
      registry.supportsMemberAgentPreset(const AgentId('qoder-cn')),
      isFalse,
    );
  });
}
