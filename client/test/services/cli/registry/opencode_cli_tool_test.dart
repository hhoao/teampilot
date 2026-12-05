import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/chat/launch/connect/launch_command_builder.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';

void main() {
  test('opencode tool is registered and launch-supported', () {
    final registry = AgentCatalog.instance;

    final tool = registry.tryGet(const AgentId('opencode'));
    expect(tool, isNotNull);
    expect(tool!.isLaunchSupported, isTrue);
    expect(
      registry.capability<ProviderCapability>(const AgentId('opencode')),
      isNotNull,
    );
    expect(
      registry.launchable.map((d) => d.id),
      contains(const AgentId('opencode')),
    );
  });

  test('LaunchCommandBuilder builds opencode args end-to-end', () {
    const team = TeamProfile(
      id: 't',
      name: 'agent',
      cli: AgentId('opencode'),
      teamMode: TeamMode.mixed,
    );
    const member = TeamMemberConfig(
      id: 'm',
      name: 'planner',
      provider: 'anthropic',
      model: 'claude-sonnet-4',
      agent: 'build',
    );

    final args = LaunchCommandBuilder.buildArgumentsFromContext(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      const CliLaunchContext(
        team: team,
        member: member,
        nativeAgentTeam: false,
        workingDirectory: '/work',
      ),
    );

    expect(args, ['--standalone']);
  });
}
