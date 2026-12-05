import 'dart:io';
import 'dart:typed_data';

import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        AcpCapability,
        CliLaunchArgProvider,
        CliLaunchConstraint,
        HeadlessCapability,
        PackageTuiExecutionCapability,
        TerminalBehaviorCapability;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentCapabilitySource, ProtocolCapability, TransportCapability;

import '../../utils/logging/logger.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';

final class LocalAgentProcessStarter implements ProcessStarter {
  LocalAgentProcessStarter({
    this.includeParentEnvironment = true,
    Future<Process> Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      Map<String, String>? environment,
      bool includeParentEnvironment,
    })?
    start,
  }) : _start = start ?? Process.start;

  final bool includeParentEnvironment;
  final Future<Process> Function(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment,
  })
  _start;

  @override
  Future<ProcessIo> start({
    required String executable,
    required List<String> arguments,
    required Map<String, String> environment,
    required String workingDirectory,
  }) async {
    final process = await _start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
      includeParentEnvironment: includeParentEnvironment,
    );
    var inputClosed = false;
    Future<void>? closeFuture;
    Future<void> closeInput() async {
      if (inputClosed) return;
      inputClosed = true;
      await process.stdin.close();
    }

    return (
      stdout: process.stdout.map((bytes) => Uint8List.fromList(bytes)),
      stderr: process.stderr.map((bytes) => Uint8List.fromList(bytes)),
      exitCode: process.exitCode,
      write: (Uint8List data) {
        if (inputClosed) throw StateError('Process input is closed');
        process.stdin.add(data);
      },
      closeInput: closeInput,
      close: () => closeFuture ??= () async {
        await closeInput();
        process.kill();
        await process.exitCode;
      }(),
      pid: process.pid,
    );
  }
}

final class AppAgentRuntimeLogger implements AgentRuntimeLogger {
  const AppAgentRuntimeLogger();

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) =>
      appLogger.w(message, error: error, stackTrace: stackTrace);

  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) =>
      appLogger.e(message, error: error, stackTrace: stackTrace);
}

final class RegistryHostCapabilitySource implements AgentCapabilitySource {
  RegistryHostCapabilitySource(this.registry);

  final AgentCapabilityCatalog registry;

  @override
  bool supports(Type port) => port == AgentCapabilitySource;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) {
    final definition = registry.tryGet(id);
    if (definition == null) return const [];
    return List<AgentCapability>.unmodifiable(
      definition.capabilities.where(
        (capability) =>
            capability is! ProtocolCapability &&
            capability is! TransportCapability &&
            capability is! AcpCapability &&
            capability is! HeadlessCapability &&
            capability is! TerminalBehaviorCapability &&
            capability is! PackageTuiExecutionCapability &&
            capability is! CliLaunchArgProvider &&
            capability is! CliLaunchConstraint,
      ),
    );
  }
}
