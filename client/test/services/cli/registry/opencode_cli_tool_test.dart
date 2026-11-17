import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/services/chat/launch/connect/launch_command_builder.dart';
import 'package:teampilot/services/cli/registry/capabilities/provider_capability.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot/services/cli/registry/launch/cli_launch_context.dart';

void main() {
  test('opencode tool is registered and launch-supported', () {
    final registry = CliToolRegistry.builtIn();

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
