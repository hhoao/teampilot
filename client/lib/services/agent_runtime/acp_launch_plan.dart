import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';

import 'local_execution.dart';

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
    final arguments = capability.launchArgCandidates(agentExecutable).first;
    final spawnEnvironment = capability.buildEnvironment(
      sessionToolDir: sessionToolDir,
      workingDirectory: workingDirectory,
      baseEnv: baseEnv,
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
          workRoot: sessionToolDir,
          pathStyle: PlanPathStyle.posix,
          operations: const [],
        ),
      ),
    );
    final planner = LaunchPlanner(
      manifest: definition.manifest,
      preflight: const LocalLaunchPreflight(),
      resourceAssembler: NeutralResourceAssembler([provider]),
      configPlanBuilder: const ConfigPlanBuilder(),
      securityPlanBuilder: SecurityPlanBuilder(
        permissionPolicy: launchPermissionPolicy,
        trustProvisioner: _trustProvisioner,
      ),
      spawnContributor: _AcpSpawnContributor(
        executable: agentExecutable,
        arguments: arguments,
        environment: spawnEnvironment,
        workingDirectory: workingDirectory,
      ),
    );
    final target = WorkTargetRef(
      id: environment.planeId,
      kind: targetKind,
      path: workingDirectory,
      pathStyle: PlanPathStyle.posix,
      executable: agentExecutable,
      configDirectory: sessionToolDir,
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
