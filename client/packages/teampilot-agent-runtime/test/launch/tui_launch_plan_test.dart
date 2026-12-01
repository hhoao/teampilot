import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import '../support/apply_test_support.dart';

void main() {
  test('TUI launch plan preserves the prepared shell invocation', () async {
    final definition = _TuiDefinition();
    final builder = TuiLaunchPlanBuilder(
      registry: AgentRegistry.fromDefinitions([definition]),
      fileSystem: MemoryFileSystem(root: '/config/claude'),
      launchPermissionPolicy: const LocalLaunchPermissionPolicy(),
    );

    final plan = await builder.build(
      environment: const EnvironmentRevision(
        planeId: 'home',
        revision: 4,
        rootIdentity: '/home/test',
      ),
      agentId: definition.id,
      sessionId: 'session-1',
      memberId: 'member-1',
      executable: '/opt/claude',
      arguments: const ['--resume', 'native-1', '--model', 'opus'],
      spawnEnvironment: const {'CLAUDE_CONFIG_DIR': '/config/claude'},
      configDirectory: '/config/claude',
      workingDirectory: '/work/project',
      securityPolicy: LaunchSecurityPolicy.fullAccess,
      providerId: 'anthropic',
      modelId: 'opus',
      resumeSessionId: 'native-1',
    );

    expect(plan.intent.agentId, definition.id);
    expect(
      plan.intent.seat,
      const SeatScope(sessionId: 'session-1', memberId: 'member-1'),
    );
    expect(plan.intent.protocol, AgentProtocol.tui);
    expect(plan.intent.transport, ExecutionTransport.localPty);
    expect(plan.intent.provider, ProviderSelection(id: 'anthropic'));
    expect(plan.intent.model, ModelSelection(id: 'opus'));
    expect(
      plan.protocol.resume,
      const ResumeRequest(nativeSession: NativeSessionHandle('native-1')),
    );
    expect(plan.spawn.executable, '/opt/claude');
    expect(plan.spawn.arguments, const [
      '--resume',
      'native-1',
      '--model',
      'opus',
    ]);
    expect(plan.spawn.environment, {'CLAUDE_CONFIG_DIR': '/config/claude'});
    expect(plan.spawn.workingDirectory, '/work/project');
    expect(plan.spawn.channelRequirements.requiresPty, isTrue);
    expect(plan.security.policy, LaunchSecurityPolicy.fullAccess);
    expect(plan.config, isA<ApplyPlan>());
    expect((plan.config as ApplyPlan).operations, isEmpty);
    expect((plan.config as ApplyPlan).workRoot.canonical, '/config/claude');
  });

  test('TUI launch planning accepts interactive ask permission', () async {
    final definition = _TuiDefinition();
    final builder = TuiLaunchPlanBuilder(
      registry: AgentRegistry.fromDefinitions([definition]),
      fileSystem: MemoryFileSystem(root: '/config/claude'),
      launchPermissionPolicy: const LocalLaunchPermissionPolicy(),
    );

    final plan = await builder.build(
      environment: const EnvironmentRevision(
        planeId: 'home',
        revision: 4,
        rootIdentity: '/home/test',
      ),
      agentId: definition.id,
      sessionId: 'session-1',
      memberId: 'member-1',
      executable: '/opt/claude',
      arguments: const [],
      spawnEnvironment: const {},
      configDirectory: '/config/claude',
      workingDirectory: '/work/project',
      securityPolicy: LaunchSecurityPolicy.ask,
    );

    expect(plan.security.policy, LaunchSecurityPolicy.ask);
    expect(plan.intent.transport, ExecutionTransport.localPty);
  });

  test('TUI launch plan takes its path style from the plan root', () async {
    final definition = _TuiDefinition();
    final builder = TuiLaunchPlanBuilder(
      registry: AgentRegistry.fromDefinitions([definition]),
      fileSystem: MemoryFileSystem(
        root: r'C:\config\claude',
        addressing: PathAddressing.windows,
      ),
      launchPermissionPolicy: const LocalLaunchPermissionPolicy(),
    );

    final plan = await builder.build(
      environment: const EnvironmentRevision(
        planeId: 'home',
        revision: 4,
        rootIdentity: r'C:\Users\test',
      ),
      agentId: definition.id,
      sessionId: 'session-1',
      memberId: 'member-1',
      executable: r'C:\cli\claude.exe',
      arguments: const [],
      spawnEnvironment: const {r'CLAUDE_CONFIG_DIR': r'C:\config\claude'},
      configDirectory: r'C:\config\claude',
      workingDirectory: r'C:\work\project',
      securityPolicy: LaunchSecurityPolicy.fullAccess,
    );

    final config = plan.config as ApplyPlan;
    expect(config.workRoot.canonical, r'C:\config\claude');
    expect(plan.intent.target.configDirectory, r'C:\config\claude');
  });
}

final class _TuiDefinition implements AgentDefinition {
  @override
  AgentId get id => const AgentId('claude');

  @override
  AgentManifest get manifest => AgentManifest(
    engineId: 'claude',
    flavorId: 'default',
    supportedAgentVersions: const {'1'},
    supportedProtocols: const {AgentProtocol.tui},
    supportedTransports: const {ExecutionTransport.localPty},
    compatibleLaunches: {
      ProtocolTransportPair(
        protocol: AgentProtocol.tui,
        transport: ExecutionTransport.localPty,
      ),
    },
    requiredPorts: const {},
    capabilities: const [],
    metadata: const AgentMetadata(
      displayName: 'Claude',
      icon: 'claude.svg',
      usageCategory: 'test',
    ),
  );

  @override
  List<AgentCapability> get capabilities => [
    StaticProtocolCapability(AgentProtocol.tui),
    StaticTransportCapability({
      ProtocolTransportPair(
        protocol: AgentProtocol.tui,
        transport: ExecutionTransport.localPty,
      ),
    }),
  ];
}
