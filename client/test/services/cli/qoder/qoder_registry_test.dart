import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';
import '../../../support/test_agent_catalog.dart';

void main() {
  test('qoder registers every required capability', () {
    final registry = TestAgentCatalog();
    registerBuiltInCliTools(registry);
    final def = registry.tryGet(const AgentId('qoder'));
    expect(def, isNotNull);
    expect(def!.isLaunchSupported, isTrue);
    final exe = registry.capability<CliExecutableCapability>(
      const AgentId('qoder'),
    )!;
    expect(exe.defaultExecutableName, 'qodercli');
    expect(exe.supportsInstaller, isTrue);
    expect(
      registry.capability<AcpCapability>(const AgentId('qoder')),
      isNotNull,
    );
    final acp = registry.capability<AcpCapability>(const AgentId('qoder'))!;
    expect(
      acp.buildEnvironment(
        sessionToolDir: '/runtime/qoder',
        workingDirectory: '/work',
      ),
      {'QODER_CONFIG_DIR': '/runtime/qoder', 'QODER_EXPOSE_TOKEN_USAGE': '1'},
    );
    expect(
      registry.supportsProtocol(const AgentId('qoder'), AgentProtocol.acp),
      isTrue,
    );
    expect(
      registry.supportsProtocol(const AgentId('qoder'), AgentProtocol.tui),
      isFalse,
    );
    expect(registry.launchesAcpOnly(const AgentId('qoder')), isTrue);
    expect(registry.supportsNativeTeam(const AgentId('qoder')), isFalse);
    expect(registry.supportsMemberAgentPreset(const AgentId('qoder')), isFalse);
  });
}
