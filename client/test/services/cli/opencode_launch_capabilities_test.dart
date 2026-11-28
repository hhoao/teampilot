import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/chat/launch/connect/launch_command_builder.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../support/test_agent_catalog.dart';

void main() {
  test('OpenCode launch rejects a tool without launch providers', () {
    final context = CliLaunchContext(
      team: const TeamProfile(
        id: 'team',
        name: 'Team',
        cli: AgentId('opencode'),
      ),
      member: const TeamMemberConfig(id: 'member', name: 'Member'),
      nativeAgentTeam: false,
      isSimpleSynthetic: true,
    );

    expect(
      () => LaunchCommandBuilder.buildArgumentsFromContext(
        context,
        executionCapabilities: _registryWithEmptyOpencodeTool(),
      ),
      throwsA(
        isA<CliLaunchCapabilityException>().having(
          (error) => error.contributionKey,
          'contribution key',
          'launch-arg-provider',
        ),
      ),
    );
  });
}

TestAgentCatalog _registryWithEmptyOpencodeTool() {
  final registry = TestAgentCatalog();
  registry.register(_EmptyOpencodeTool());
  return registry;
}

final class _EmptyOpencodeTool implements TestCliTool {
  @override
  AgentId get id => const AgentId('opencode');

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<AgentCapability> get capabilities => const [
    FullAccessOnlyCliLaunchSecurityCapability(),
  ];
}
