import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';

final class AcpLaunchPlanBuilder {
  AcpLaunchPlanBuilder({
    required this.registry,
    required this.fileSystem,
    required this.launchPermissionPolicy,
    this.discoveredAdapterPath,
  }) : _trustProvisioner = WorkspaceTrustProvisioner(
         codec: const UnsupportedTrustPolicyCodec(),
         fileSystem: fileSystem,
       );

  final AgentRegistry registry;
  final AgentWritableFileSystem fileSystem;
  final LaunchPermissionPolicy launchPermissionPolicy;
  final String? Function()? discoveredAdapterPath;

  final WorkspaceTrustProvisioner _trustProvisioner;

  Future<LaunchPlan> build({
    required api.AcpCapability capability,
    required EnvironmentRevision environment,
    required AgentId agentId,
    required String sessionId,
    required String memberId,
    required String executable,
    required String sessionToolDir,
    required String workingDirectory,
    required Map<String, String> baseEnv,
    required LaunchSecurityPolicy securityPolicy,
    String providerId = '',
    String modelId = '',
    String? resumeSessionId,
    ExecutionTransport transport = ExecutionTransport.localPipe,
    WorkTargetKind targetKind = WorkTargetKind.local,
  }) async {
    if (transport == ExecutionTransport.sshExec &&
        targetKind != WorkTargetKind.ssh) {
      throw StateError('SSH ACP launch requires an SSH work target');
    }
    if (targetKind != WorkTargetKind.local &&
        transport == ExecutionTransport.localPipe) {
      throw StateError('Remote ACP launch cannot use a local pipe');
    }
    final definition = registry.require(agentId);
    final discovered = discoveredAdapterPath?.call()?.trim() ?? '';
    final agentExecutable =
        discovered.contains('/') || discovered.contains(r'\')
        ? discovered
        : capability.agentExecutable(executable);
    // `launchArgCandidates` yields full argv (executable + ACP flags), while a
    // [SpawnPlan] pairs `executable` with the arguments *after* argv[0].
    final argv = capability.launchArgCandidates(agentExecutable).first;
    final spawnExecutable = argv.first;
    final arguments = argv.skip(1).toList(growable: false);
    final spawnEnvironment = capability.buildEnvironment(
      sessionToolDir: sessionToolDir,
      workingDirectory: workingDirectory,
      baseEnv: acpLaunchBaseEnvironment(
        baseEnv: baseEnv,
        executable: executable,
        securityPolicy: securityPolicy,
      ),
    );
    final provider = _AcpResourceProvider(
      contribution: ResourceContribution(
        id: 'acp-session',
        requestId: 'acp-session',
        provenance: const ResourceProvenance(
          sourceId: 'acp',
          kind: ResourceKind.other,
        ),
        config: ApplyPlan(
          workRoot: RootedPath.inPlane(
            sessionToolDir,
            addressing: fileSystem.addressing,
          ),
          operations: const [],
        ),
      ),
    );
    final planner = LaunchPlanner(
      manifest: definition.manifest,
      preflight: const _AcpLaunchPreflight(),
      resourceAssembler: NeutralResourceAssembler([provider]),
      configPlanBuilder: ConfigPlanBuilder(addressing: fileSystem.addressing),
      securityPlanBuilder: SecurityPlanBuilder(
        permissionPolicy: launchPermissionPolicy,
        trustProvisioner: _trustProvisioner,
        addressing: fileSystem.addressing,
      ),
      spawnContributor: _AcpSpawnContributor(
        executable: spawnExecutable,
        arguments: arguments,
        environment: spawnEnvironment,
        workingDirectory: workingDirectory,
      ),
    );
    final target = WorkTargetRef(
      id: environment.planeId,
      kind: targetKind,
      path: workingDirectory,
      executable: spawnExecutable,
      configDirectory: sessionToolDir,
      // A remote target must declare the environment its process runs with; the
      // caller already computed the remote-appropriate env, so surface it here
      // so the planner's remote staging checks can pass.
      environment: targetKind == WorkTargetKind.local ? null : spawnEnvironment,
    );
    return planner.build(
      LaunchIntent(
        agentId: agentId,
        seat: SeatScope(sessionId: sessionId, memberId: memberId),
        target: target,
        protocol: AgentProtocol.acp,
        transport: transport,
        provider: ProviderSelection(id: providerId),
        model: ModelSelection(id: modelId),
        security: SecurityPolicyRequest(policy: securityPolicy),
        resources: [
          ResourceRequest(id: 'acp-session', kind: ResourceKind.other),
        ],
        resume: resumeSessionId == null || resumeSessionId.isEmpty
            ? null
            : ResumeRequest(
                nativeSession: NativeSessionHandle(resumeSessionId),
              ),
      ),
    );
  }
}

/// Keys every ACP adapter can read without a per-CLI branch in this planner.
///
/// [executable] is the CLI the user selected. On SSH that is already the
/// remote path. Adapters copy it into their own bin variable. An explicit
/// value already present in [baseEnv] is left alone.
Map<String, String> acpLaunchBaseEnvironment({
  required Map<String, String> baseEnv,
  required String executable,
  required LaunchSecurityPolicy securityPolicy,
}) {
  final env = Map<String, String>.of(baseEnv);
  env.putIfAbsent('TEAMILOT_CLI_EXECUTABLE', () => executable);
  env.putIfAbsent(
    'TEAMILOT_ACP_APPROVAL',
    () => securityPolicy.requiresDangerousExecution
        ? 'full_access'
        : securityPolicy.approval.name,
  );
  return env;
}

/// ACP seats run over a local pipe or SSH exec only. Unlike
/// [LocalLaunchPreflight], this accepts an SSH work target so remote ACP seats
/// can plan their spawn; the planner's static checks still enforce the staged
/// executable/config/environment for remote targets.
final class _AcpLaunchPreflight implements LaunchPreflight {
  const _AcpLaunchPreflight();

  @override
  Future<List<AgentDiagnostic>> check(
    LaunchIntent intent,
    AgentManifest manifest,
  ) async {
    final expectedKind = switch (intent.transport) {
      ExecutionTransport.localPipe => WorkTargetKind.local,
      ExecutionTransport.sshExec => WorkTargetKind.ssh,
      _ => null,
    };
    if (expectedKind == null || intent.target.kind != expectedKind) {
      return const [
        AgentDiagnostic(
          code: 'transport_not_configured',
          message: 'ACP execution requires a local pipe or SSH exec transport',
        ),
      ];
    }
    if (intent.target.executable == null ||
        intent.target.executable!.trim().isEmpty ||
        intent.target.configDirectory == null ||
        intent.target.configDirectory!.trim().isEmpty) {
      return const [
        AgentDiagnostic(
          code: 'target_incomplete',
          message: 'Executable and config directory are required',
        ),
      ];
    }
    return const [];
  }
}

final class _AcpResourceProvider implements ResourceProvider {
  const _AcpResourceProvider({required this.contribution});

  final ResourceContribution contribution;

  @override
  Future<List<ResourceContribution>> provide(ResourceRequest request) async =>
      request.id == contribution.requestId ? [contribution] : const [];
}

final class _AcpSpawnContributor implements SpawnPlanContributor {
  const _AcpSpawnContributor({
    required this.executable,
    required this.arguments,
    required this.environment,
    required this.workingDirectory,
  });

  final String executable;
  final List<String> arguments;
  final Map<String, String> environment;
  final String workingDirectory;

  @override
  SpawnPlan build(LaunchIntent intent, ConfigPlan config) => SpawnPlan(
    executable: executable,
    arguments: arguments,
    environment: environment,
    workingDirectory: workingDirectory,
    channelRequirements: const ChannelRequirements(
      requiresPty: false,
      supportsInput: true,
      supportsOutput: true,
      supportsError: true,
    ),
  );
}
