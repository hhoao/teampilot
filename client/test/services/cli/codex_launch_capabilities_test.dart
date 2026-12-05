import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/services/chat/launch/connect/launch_command_builder.dart';

import '../../support/test_agent_catalog.dart';

void main() {
  test('Codex mixed-mode launch rejects a tool without launch providers', () {
    final context = CliLaunchContext(
      team: const TeamProfile(
        id: 'team',
        name: 'Team',
        cli: AgentId('codex'),
        teamMode: TeamMode.mixed,
      ),
      member: const TeamMemberConfig(id: 'member', name: 'Member'),
    );

    expect(
      () => LaunchCommandBuilder.buildArgumentsFromContext(
        context,
        executionCapabilities: _registryWithEmptyCodexTool(),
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

TestAgentCatalog _registryWithEmptyCodexTool() {
  final registry = TestAgentCatalog();
  registry.register(_EmptyCodexTool());
  return registry;
}

final class _EmptyCodexTool implements TestCliTool {
  @override
  AgentId get id => const AgentId('codex');

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<AgentCapability> get capabilities => const [
    FullAccessOnlyCliLaunchSecurityCapability(),
  ];
}
