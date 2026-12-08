import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/agent_runtime/acp_launch_plan.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';

void main() {
  test('spawn arguments exclude the executable from the full argv candidate',
      () async {
    final plan = await AcpLaunchPlanBuilder(
      registry: AgentRegistry.fromDefinitions(const [_Definition()]),
      fileSystem: LocalFilesystem(),
      launchPermissionPolicy: const LocalLaunchPermissionPolicy(),
    ).build(
      capability: const _Capability(),
      environment: const EnvironmentRevision(
        planeId: 'home',
        revision: 1,
        rootIdentity: '/test-home',
      ),
      agentId: const AgentId('fake'),
      sessionId: 'session',
      memberId: 'member',
      executable: '/opt/opencode',
      sessionToolDir: '/work/opencode',
      workingDirectory: '/work',
      baseEnv: const {},
      securityPolicy: LaunchSecurityPolicy.fullAccess,
    );

    // `launchArgCandidates` returns full argv (executable + flags), while a
    // SpawnPlan pairs `executable` with arguments *after* argv[0]. Keeping the
    // executable in both places spawns it twice; OpenCode v2 treats the extra
    // positional argument as a malformed command and exits at the handshake.
    expect(plan.spawn.executable, '/opt/opencode');
    expect(plan.spawn.arguments, ['acp']);
    expect(plan.intent.target.executable, '/opt/opencode');
  });
}

final class _Definition implements AgentDefinition {
  const _Definition();

  @override
  AgentId get id => const AgentId('fake');

  @override
  AgentManifest get manifest => AgentManifest(
    engineId: 'fake',
    flavorId: 'default',
    supportedAgentVersions: const {'1'},
    supportedProtocols: const {AgentProtocol.acp},
    supportedTransports: const {ExecutionTransport.localPipe},
    compatibleLaunches: {
      ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.localPipe,
      ),
    },
    requiredPorts: const {},
    capabilities: const [],
    metadata: const AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      usageCategory: 'test',
    ),
  );

  @override
  List<AgentCapability> get capabilities => [
    const _Capability(),
    StaticProtocolCapability(AgentProtocol.acp),
    StaticTransportCapability({
      ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.localPipe,
      ),
    }),
  ];
}

final class _Capability
    implements api.AcpCapability, api.PackageAcpExecutionCapability {
  const _Capability();

  @override
  Duration get startupTimeout => const Duration(seconds: 2);

  @override
  String agentExecutable(String cliExecutable) => cliExecutable;

  @override
  List<List<String>> launchArgCandidates(String executable) => [
    [executable, 'acp'],
  ];

  @override
  api.AcpAgentTranslator get translator => const _Translator();

  @override
  String? get authenticateMethodId => null;

  @override
  Future<String?> resolveAuthenticateMethodId(Map<String, String> env) async =>
      null;

  @override
  bool get forwardSessionNewMcpServers => false;

  @override
  bool get supportsAdditionalDirectories => true;

  @override
  bool get supportsInPlaceSessionLoad => false;

  @override
  Map<String, String> get agentStatusEnvironment => const {};

  @override
  Map<String, Object?> sessionNewMeta(Map<String, String> env) => const {};

  @override
  Map<String, String> buildEnvironment({
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String>? baseEnv,
  }) => Map<String, String>.of(baseEnv ?? const {});
}

final class _Translator extends api.AcpAgentTranslator {
  const _Translator();

  @override
  List<String> get flagCandidates => const [];

  @override
  List<String> get blockingClientMethods => const [];

  @override
  List<String> get notificationClientMethods => const [];

  @override
  String translateStopError(Object error, {required bool suppressAbort}) =>
      error.toString();
}
