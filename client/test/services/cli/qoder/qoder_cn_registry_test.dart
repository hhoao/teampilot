import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';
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
