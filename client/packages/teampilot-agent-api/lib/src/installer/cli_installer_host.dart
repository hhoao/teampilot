import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../installer/installer_types.dart';

/// Runtime facade for [CliExecutableCapability] implementations.
abstract interface class CliInstallerHost {
  HostExecutionEnvironment get hostEnvironment;

  HostScriptRunner get scriptRunner;

  bool get isWindows => hostEnvironment.isWindowsHost;

  void report(CliInstallPhase phase, {String? detail});

  Future<CliInstallerCommandResult> runLocal(
    CliInstallerCommand command, {
    required CliInstallPhase phase,
    bool streamOutput = false,
  });

  /// Resolves [script] against the user's default terminal and runs it.
  Future<CliInstallerCommandResult> runLocalScript(
    PlatformScript script, {
    required CliInstallPhase phase,
    bool streamOutput = false,
  });

  Future<CliInstallerCommandResult> runSsh(
    SshProfile profile,
    CliInstallerCommand command,
  );

  Future<String?> locateExecutable(String name);

  Future<String?> locateLocalNpm();

  Future<String?> locateRemoteNpm(SshProfile profile);

  bool get isCancelled;
}
