import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'config_plan_builder.dart';
import 'resource_assembler.dart';
import 'security_plan_builder.dart';

final class LaunchPlanner {
  LaunchPlanner({
    required this.manifest,
    required this.preflight,
    required this.resourceAssembler,
    required this.configPlanBuilder,
    required this.securityPlanBuilder,
    required this.spawnContributor,
  });

  final AgentManifest manifest;
  final LaunchPreflight preflight;
  final NeutralResourceAssembler resourceAssembler;
  final ConfigPlanBuilder configPlanBuilder;
  final SecurityPlanBuilder securityPlanBuilder;
  final SpawnPlanContributor spawnContributor;

  Future<LaunchPlan> build(LaunchIntent intent) async {
    final diagnostics = <AgentDiagnostic>[
      ..._validateStatic(intent),
      ...await preflight.check(intent, manifest),
    ];
    if (diagnostics.any((d) => d.severity == DiagnosticSeverity.error)) {
      throw LaunchPlanningException(diagnostics);
    }
    final snapshot = await resourceAssembler.assemble(
      target: intent.target,
      configRoot: intent.target.configDirectory!,
      requests: intent.resources,
    );
    if (snapshot.hasErrors) {
      throw LaunchPlanningException(snapshot.diagnostics);
    }
    final resourceConfig = configPlanBuilder.build(snapshot);
    final securityBuild = await securityPlanBuilder.build(
      intent,
      resourceConfig,
    );
    final config = securityBuild.config;
    var spawn = spawnContributor.build(intent, config);
    final environment = Map<String, String>.from(spawn.environment);
    for (final operation in config.operations) {
      if (operation is AddEnvironment) {
        environment[operation.name] = operation.value;
      }
    }
    if (environment.length != spawn.environment.length ||
        environment.entries.any(
          (entry) => spawn.environment[entry.key] != entry.value,
        )) {
      spawn = SpawnPlan(
        executable: spawn.executable,
        arguments: spawn.arguments,
        environment: environment,
        workingDirectory: spawn.workingDirectory,
        channelRequirements: spawn.channelRequirements,
      );
    }
    final spawnDiagnostics = _validateSpawn(intent, spawn);
    if (spawnDiagnostics.any(
      (diagnostic) => diagnostic.severity == DiagnosticSeverity.error,
    )) {
      throw LaunchPlanningException(spawnDiagnostics);
    }
    return LaunchPlan(
      intent: intent,
      spawn: spawn,
      config: config,
      protocol: ProtocolPlan(protocol: intent.protocol, resume: intent.resume),
      security: securityBuild.security,
      diagnostics: diagnostics,
    );
  }

  List<AgentDiagnostic> _validateStatic(LaunchIntent intent) {
    final diagnostics = <AgentDiagnostic>[];
    final pair = ProtocolTransportPair(
      protocol: intent.protocol,
      transport: intent.transport,
    );
    if (!manifest.compatibleLaunches.contains(pair)) {
      diagnostics.add(
        const AgentDiagnostic(
          code: 'unsupported_launch',
          message:
              'Agent manifest does not support this protocol/transport pair',
        ),
      );
    }
    final target = intent.target;
    if (target.id.trim().isEmpty ||
        target.path.trim().isEmpty ||
        target.configDirectory == null ||
        target.configDirectory!.trim().isEmpty) {
      diagnostics.add(
        const AgentDiagnostic(
          code: 'target_incomplete',
          message: 'Work target id, path, and config directory are required',
        ),
      );
    }
    if (target.isRemote) {
      if (target.executable == null || target.executable!.trim().isEmpty) {
        diagnostics.add(
          const AgentDiagnostic(
            code: 'remote_executable_missing',
            message: 'Remote executable must be staged explicitly',
          ),
        );
      }
      if (target.configDirectory == null ||
          target.configDirectory!.trim().isEmpty) {
        diagnostics.add(
          const AgentDiagnostic(
            code: 'remote_config_missing',
            message: 'Remote config directory must be staged explicitly',
          ),
        );
      }
      if (target.environment.isEmpty) {
        diagnostics.add(
          const AgentDiagnostic(
            code: 'remote_environment_missing',
            message: 'Remote environment must be staged explicitly',
          ),
        );
      }
    }
    if (!_targetSupportsTransport(target.kind, intent.transport)) {
      diagnostics.add(
        const AgentDiagnostic(
          code: 'target_transport_mismatch',
          message: 'Execution transport does not match work target kind',
        ),
      );
    }
    return diagnostics;
  }

  List<AgentDiagnostic> _validateSpawn(LaunchIntent intent, SpawnPlan spawn) {
    final diagnostics = <AgentDiagnostic>[];
    if (spawn.executable.trim().isEmpty ||
        spawn.workingDirectory.trim().isEmpty) {
      diagnostics.add(
        const AgentDiagnostic(
          code: 'spawn_incomplete',
          message: 'Spawn executable and working directory are required',
        ),
      );
    }
    if (!spawn.channelRequirements.supportsInput ||
        !spawn.channelRequirements.supportsOutput) {
      diagnostics.add(
        const AgentDiagnostic(
          code: 'spawn_channel_incomplete',
          message: 'Spawn channel must support input and output',
        ),
      );
    }
    final transportRequiresPty = switch (intent.transport) {
      ExecutionTransport.localPty || ExecutionTransport.sshPty => true,
      ExecutionTransport.localPipe || ExecutionTransport.sshExec => false,
      ExecutionTransport.wsl || ExecutionTransport.container => null,
    };
    if (transportRequiresPty != null &&
        spawn.channelRequirements.requiresPty != transportRequiresPty) {
      diagnostics.add(
        const AgentDiagnostic(
          code: 'spawn_pty_mismatch',
          message: 'Spawn PTY requirement does not match the transport',
        ),
      );
    }
    if (intent.target.isRemote) {
      if (spawn.executable != intent.target.executable) {
        diagnostics.add(
          const AgentDiagnostic(
            code: 'remote_executable_mismatch',
            message: 'Spawn executable does not match the staged target',
          ),
        );
      }
      if (spawn.workingDirectory != intent.target.path) {
        diagnostics.add(
          const AgentDiagnostic(
            code: 'remote_work_root_mismatch',
            message: 'Spawn working directory does not match the target',
          ),
        );
      }
      if (intent.target.environment.entries.any(
        (entry) => spawn.environment[entry.key] != entry.value,
      )) {
        diagnostics.add(
          const AgentDiagnostic(
            code: 'remote_environment_mismatch',
            message: 'Spawn environment does not match the staged target',
          ),
        );
      }
    }
    return diagnostics;
  }

  bool _targetSupportsTransport(
    WorkTargetKind kind,
    ExecutionTransport transport,
  ) {
    return switch (kind) {
      WorkTargetKind.local =>
        transport == ExecutionTransport.localPipe ||
            transport == ExecutionTransport.localPty,
      WorkTargetKind.ssh =>
        transport == ExecutionTransport.sshExec ||
            transport == ExecutionTransport.sshPty,
      WorkTargetKind.wsl => transport == ExecutionTransport.wsl,
      WorkTargetKind.container => true,
    };
  }
}

final class LaunchPlanningException implements Exception {
  const LaunchPlanningException(this.diagnostics);

  final List<AgentDiagnostic> diagnostics;

  @override
  String toString() =>
      'Launch planning failed: ${diagnostics.map((d) => d.code).join(', ')}';
}
