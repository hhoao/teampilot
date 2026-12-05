import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  const assembler = CliLaunchArgAssembler();

  setUp(() => AgentCatalog.instance.configureForTestWithNoopPorts());

  test('rejects policies not declared by built-in security capabilities', () {
    final registry = AgentCatalog.instance;
    final unsupportedContext = CliLaunchContext(
      team: TeamProfile(id: 'team', name: 'Team'),
      member: TeamMemberConfig(id: 'member', name: 'Member'),
      launchSecurityPolicy: LaunchSecurityPolicy.askReadOnlyTrusted,
    );

    for (final cli in builtInAgentIds) {
      final tool = registry.tryGet(cli)!;

      expect(
        () => assembler.assemble(tool, unsupportedContext),
        throwsA(
          isA<CliLaunchCapabilityException>()
              .having((error) => error.cli.value, 'cli', cli.value)
              .having(
                (error) => error.contributionKey,
                'contributionKey',
                'launch-security-policy',
              )
              .having(
                (error) => error.reason,
                'reason',
                contains('fullAccess'),
              ),
        ),
        reason: cli.value,
      );
    }
  });

  test('rejects undeclared headless launch security policies', () {
    final tool = AgentCatalog.instance.tryGet(const AgentId('codex'))!;
    const headlessContext = HeadlessLaunchContext(
      prompt: 'hello',
      model: '',
      effort: '',
      configDir: '/tmp/config',
      securityPolicy: LaunchSecurityPolicy.cliDefault,
    );

    expect(
      () => assembler.assembleHeadless(tool, headlessContext),
      throwsA(
        isA<CliLaunchCapabilityException>()
            .having((error) => error.cli, 'cli', const AgentId('codex'))
            .having(
              (error) => error.contributionKey,
              'contributionKey',
              'launch-security-policy',
            )
            .having((error) => error.reason, 'reason', contains('fullAccess')),
      ),
    );
  });
}
