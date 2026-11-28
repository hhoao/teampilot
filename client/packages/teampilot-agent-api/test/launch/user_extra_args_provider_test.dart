import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import 'package:teampilot_common/agent_id.dart';

void main() {
  final context = CliLaunchContext(
    team: TeamProfile(
      id: 'team',
      name: 'Team',
      extraArgs: '--team-flag "team value"',
    ),
    member: TeamMemberConfig(
      id: 'member',
      name: 'Member',
      extraArgs: r"--member-flag 'member value' --literal=two\ words",
    ),
  );

  test('emits team extra args before member extra args in user phase', () {
    final contributions = const UserExtraArgsProvider()
        .buildLaunchArgs(context)
        .toList();

    expect(contributions.map((contribution) => contribution.key), [
      'user-extra-args.team',
      'user-extra-args.member',
    ]);
    expect(contributions.map((contribution) => contribution.phase), [
      LaunchArgPhase.user,
      LaunchArgPhase.user,
    ]);
    expect(contributions.expand((contribution) => contribution.args), [
      '--team-flag',
      'team value',
      '--member-flag',
      'member value',
      r'--literal=two words',
    ]);
  });

  test('filters blank extra args without adding empty contributions', () {
    final blankContext = CliLaunchContext(
      team: TeamProfile(id: 'team', name: 'Team', extraArgs: '  '),
      member: TeamMemberConfig(id: 'member', name: 'Member', extraArgs: ''),
    );

    expect(
      const UserExtraArgsProvider().buildLaunchArgs(blankContext),
      isEmpty,
    );
  });

  test('assembler preserves raw token boundaries and user phase ordering', () {
    final tool = _FakeCliTool([
      const UserExtraArgsProvider(),
      _EarlierProvider(),
    ]);

    expect(const CliLaunchArgAssembler().assemble(tool, context), [
      '--built-in',
      '--team-flag',
      'team value',
      '--member-flag',
      'member value',
      r'--literal=two words',
    ]);
  });
}

final class _FakeCliTool implements kernel.AgentDefinition {
  _FakeCliTool(this._capabilities);

  @override
  List<kernel.AgentCapability> get capabilities => [
    const FullAccessOnlyCliLaunchSecurityCapability(),
    ..._capabilities,
  ];

  final List<AgentCapability> _capabilities;

  @override
  AgentId get id => const AgentId('claude');

  @override
  kernel.AgentManifest get manifest => kernel.AgentManifest(
    engineId: 'claude',
    flavorId: 'test',
    supportedAgentVersions: const {'*'},
    supportedProtocols: const {kernel.AgentProtocol.acp},
    supportedTransports: const {kernel.ExecutionTransport.localPipe},
    compatibleLaunches: {
      const kernel.ProtocolTransportPair(
        protocol: kernel.AgentProtocol.acp,
        transport: kernel.ExecutionTransport.localPipe,
      ),
    },
    requiredPorts: const {},
    capabilities: const [],
    metadata: kernel.AgentMetadata(
      displayName: 'Claude',
      icon: '',
      usageCategory: 'cli',
    ),
  );
}

final class _EarlierProvider implements CliLaunchArgProvider {
  @override
  Iterable<CliLaunchArgContribution> buildLaunchArgs(CliLaunchContext context) {
    return [
      CliLaunchArgContribution(
        key: 'built-in',
        phase: LaunchArgPhase.behavior,
        args: ['--built-in'],
      ),
    ];
  }
}
