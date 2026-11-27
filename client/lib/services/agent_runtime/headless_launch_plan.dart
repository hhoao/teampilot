import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';

import '../cli/registry/launch/cli_launch_arg_assembler.dart';
import 'local_execution.dart';

final class HeadlessLaunchPlanBuilder {
  HeadlessLaunchPlanBuilder({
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
    required api.HeadlessCapability capability,
    required api.HeadlessLaunchContext context,
    required api.HeadlessProvisionResult provision,
    required String executable,
    required EnvironmentRevision environment,
    required AgentId agentId,
    required String sessionId,
    required LaunchSecurityPolicy securityPolicy,
  }) async {
    final definition = registry.require(agentId);
    final tool = _CliToolDefinition(definition);
    final arguments = const CliLaunchArgAssembler().assembleHeadless(
      tool,
      context,
    );
    final configFiles = capability.configFiles(context);
    final operations = <ConfigOperation>[
      for (var index = 0; index < configFiles.length; index++)
        WriteText(
          id: 'config-$index',
          path: configFiles[index].relativePath,
          blobDigest: PlanBlob.fromBytes(
            utf8.encode(configFiles[index].contents),
          ).digest,
        ),
      for (final entry in provision.extraEnvironment.entries)
        AddEnvironment(
          id: 'provision-env-${entry.key}',
          name: entry.key,
          value: entry.value,
        ),
    ];
    final blobs = [
      for (final file in configFiles)
        PlanBlob.fromBytes(utf8.encode(file.contents)),
    ];
    final provider = _HeadlessResourceProvider(
      contribution: ResourceContribution(
        id: 'headless-config',
        requestId: 'headless',
        provenance: const ResourceProvenance(
          sourceId: 'headless',
          kind: ResourceKind.other,
        ),
        config: ApplyPlan(
          workRoot: context.configDir,
          pathStyle: PlanPathStyle.posix,
          operations: operations,
          blobs: blobs,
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
      spawnContributor: _HeadlessSpawnContributor(
        executable: executable,
        arguments: arguments,
        environment: {
          ...capability.buildEnvironment(context),
          ...provision.extraEnvironment,
        },
        workingDirectory: context.workingDirectory ?? context.configDir,
      ),
    );
    final target = WorkTargetRef(
      id: environment.planeId,
      kind: WorkTargetKind.local,
      path: context.workingDirectory ?? context.configDir,
      pathStyle: PlanPathStyle.posix,
      executable: executable,
      configDirectory: context.configDir,
    );
    return planner.build(
      LaunchIntent(
        agentId: agentId,
        seat: SeatScope(sessionId: sessionId, memberId: 'headless'),
        target: target,
        protocol: AgentProtocol.headless,
        transport: ExecutionTransport.localPipe,
        provider: ProviderSelection(id: context.providerId),
        model: ModelSelection(id: context.model),
        security: SecurityPolicyRequest(policy: securityPolicy),
        resources: [ResourceRequest(id: 'headless', kind: ResourceKind.other)],
      ),
    );
  }
}

final class _HeadlessResourceProvider implements ResourceProvider {
  const _HeadlessResourceProvider({required this.contribution});

  final ResourceContribution contribution;

  @override
  Future<List<ResourceContribution>> provide(ResourceRequest request) async =>
      request.id == contribution.requestId ? [contribution] : const [];
}

final class _HeadlessSpawnContributor implements SpawnPlanContributor {
  const _HeadlessSpawnContributor({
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

final class _CliToolDefinition implements api.CliToolDefinition {
  const _CliToolDefinition(this._definition);

  final AgentDefinition _definition;

  @override
  AgentId get id => _definition.id;

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<api.CliCapability> get capabilities =>
      _definition.capabilities.whereType<api.CliCapability>();
}
