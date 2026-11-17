import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/built_in_cli_tools.dart';
import 'package:teampilot/services/cli/registry/capabilities/acp_capability.dart';
import 'package:teampilot/services/cli/registry/capabilities/cli_executable_capability.dart';
import 'package:teampilot/services/cli/registry/capabilities/cli_transport_capability.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('qoder registers every required capability', () {
    final registry = CliToolRegistry();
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
      registry
          .capability<CliTransportCapability>(const AgentId('qoder'))!
          .supported,
      {CliTransport.acp},
    );
    expect(registry.launchesAcpOnly(const AgentId('qoder')), isTrue);
    expect(registry.supportsNativeTeam(const AgentId('qoder')), isFalse);
    expect(registry.supportsMemberAgentPreset(const AgentId('qoder')), isFalse);
  });
}
