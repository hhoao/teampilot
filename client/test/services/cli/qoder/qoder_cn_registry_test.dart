import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/built_in_cli_tools.dart';
import 'package:teampilot/services/cli/registry/capabilities/acp_capability.dart';
import 'package:teampilot/services/cli/registry/capabilities/cli_executable_capability.dart';
import 'package:teampilot/services/cli/registry/capabilities/cli_transport_capability.dart';
import 'package:teampilot/services/cli/registry/capabilities/provider_capability.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('qoder-cn registers every required capability', () {
    final registry = CliToolRegistry();
    registerBuiltInCliTools(registry);
    final def = registry.tryGet(const AgentId('qoder-cn'));
    expect(def, isNotNull);
    expect(def!.isLaunchSupported, isTrue);

    final exe = registry.capability<CliExecutableCapability>(
      const AgentId('qoder-cn'),
    )!;
    expect(exe.defaultExecutableName, 'qoderclicn');
    expect(exe.preferencesPathKey, 'qoder-cn');
    expect(exe.supportsInstaller, !Platform.isWindows);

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
      registry
          .capability<CliTransportCapability>(const AgentId('qoder-cn'))!
          .supported,
      {CliTransport.acp},
    );
    expect(registry.launchesAcpOnly(const AgentId('qoder-cn')), isTrue);
    expect(registry.supportsNativeTeam(const AgentId('qoder-cn')), isFalse);
    expect(
      registry.supportsMemberAgentPreset(const AgentId('qoder-cn')),
      isFalse,
    );
  });
}
