import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import '../config_plan_builder.dart';
import '../launch_planner.dart';
import '../resource_assembler.dart';
import '../security_plan_builder.dart';
import '../workspace_trust_provisioner.dart';
import 'local_execution_policy.dart';

final class TuiLaunchPlanBuilder {
  TuiLaunchPlanBuilder({
    required this.registry,
    required this.fileSystem,
    required this.launchPermissionPolicy,
  }) : _trustProvisioner = WorkspaceTrustProvisioner(
         codec: const UnsupportedTrustPolicyCodec(),
         fileSystem: fileSystem,
       );

  final AgentRegistry registry;
  final AgentWritableFileSystem fileSystem;
  final LaunchPermissionPolicy launchPermissionPolicy;
  final WorkspaceTrustProvisioner _trustProvisioner;

  Future<LaunchPlan> build({
    required EnvironmentRevision environment,
    required AgentId agentId,
    required String sessionId,
    required String memberId,
    required String executable,
    required List<String> arguments,
    required Map<String, String> spawnEnvironment,
    required String configDirectory,
    required String workingDirectory,
    required LaunchSecurityPolicy securityPolicy,
    String providerId = '',
    String modelId = '',
    String? resumeSessionId,
    ExecutionTransport transport = ExecutionTransport.localPty,
    WorkTargetKind targetKind = WorkTargetKind.local,
  }) async {
    if (transport != ExecutionTransport.localPty &&
        transport != ExecutionTransport.sshPty) {
      throw StateError('TUI launch requires a PTY transport');
    }
    if (targetKind == WorkTargetKind.local &&
        transport != ExecutionTransport.localPty) {
      throw StateError('Local TUI launch requires a local PTY');
    }
    if (targetKind != WorkTargetKind.local &&
        transport != ExecutionTransport.sshPty) {
      throw StateError('Remote TUI launch requires an SSH PTY');
    }
    final definition = registry.require(agentId);
    final provider = _TuiResourceProvider(
      contribution: ResourceContribution(
        id: 'tui-session',
        requestId: 'tui-session',
        provenance: const ResourceProvenance(
          sourceId: 'tui',
          kind: ResourceKind.other,
        ),
        config: ApplyPlan(
          workRoot: RootedPath.inPlane(
            configDirectory,
            addressing: fileSystem.addressing,
          ),
          operations: const [],
        ),
      ),
    );
    final planner = LaunchPlanner(
      manifest: definition.manifest,
      preflight: const LocalLaunchPreflight(),
      resourceAssembler: NeutralResourceAssembler([provider]),
      configPlanBuilder: ConfigPlanBuilder(addressing: fileSystem.addressing),
      securityPlanBuilder: SecurityPlanBuilder(
        permissionPolicy: launchPermissionPolicy,
        trustProvisioner: _trustProvisioner,
        addressing: fileSystem.addressing,
      ),
      spawnContributor: _TuiSpawnContributor(
        executable: executable,
        arguments: arguments,
        environment: spawnEnvironment,
        workingDirectory: workingDirectory,
      ),
    );
    return planner.build(
      LaunchIntent(
        agentId: agentId,
        seat: SeatScope(sessionId: sessionId, memberId: memberId),
        target: WorkTargetRef(
          id: environment.planeId,
          kind: targetKind,
          path: workingDirectory,
          executable: executable,
          configDirectory: configDirectory,
        ),
        protocol: AgentProtocol.tui,
        transport: transport,
        provider: ProviderSelection(id: providerId),
        model: ModelSelection(id: modelId),
        security: SecurityPolicyRequest(policy: securityPolicy),
        resources: [
          ResourceRequest(id: 'tui-session', kind: ResourceKind.other),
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

final class _TuiResourceProvider implements ResourceProvider {
  const _TuiResourceProvider({required this.contribution});

  final ResourceContribution contribution;

  @override
  Future<List<ResourceContribution>> provide(ResourceRequest request) async =>
      request.id == contribution.requestId ? [contribution] : const [];
}

final class _TuiSpawnContributor implements SpawnPlanContributor {
  const _TuiSpawnContributor({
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
      requiresPty: true,
      supportsInput: true,
      supportsOutput: true,
      supportsError: true,
    ),
  );
}
