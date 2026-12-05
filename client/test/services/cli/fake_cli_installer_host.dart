import 'package:teampilot_agent_api/teampilot_agent_api.dart';

typedef FakeSshResponse =
    CliInstallerCommandResult Function(CliInstallerCommand command);

final class FakeCliInstallerHost implements CliInstallerHost {
  FakeCliInstallerHost({
    required this.sshResponses,
    this.windows = false,
    this.executablePaths = const {},
  });

  final FakeSshResponse sshResponses;
  final bool windows;

  /// What `locateExecutable` resolves, keyed by executable name.
  final Map<String, String> executablePaths;
  final locatedExecutables = <String>[];
  final sshCommands = <String>[];
  final reported = <CliInstallPhase>[];
  final runLocalScripts = <PlatformScript>[];

  @override
  HostExecutionEnvironment get hostEnvironment =>
      HostExecutionEnvironment.resolve(
        isWindowsHost: windows,
        storageMode: StorageBackendMode.native,
      );

  @override
  bool get isWindows => windows;

  @override
  HostScriptRunner get scriptRunner => hostEnvironment.scriptRunner;

  @override
  void report(CliInstallPhase phase, {String? detail}) => reported.add(phase);

  @override
  Future<CliInstallerCommandResult> runLocal(
    CliInstallerCommand command, {
    required CliInstallPhase phase,
    bool streamOutput = false,
  }) async => const CliInstallerCommandResult(exitCode: 1);

  @override
  Future<CliInstallerCommandResult> runLocalScript(
    PlatformScript script, {
    required CliInstallPhase phase,
    bool streamOutput = false,
  }) async {
    runLocalScripts.add(script);
    return const CliInstallerCommandResult(exitCode: 0);
  }

  @override
  Future<CliInstallerCommandResult> runSsh(
    SshProfile profile,
    CliInstallerCommand command,
  ) async {
    sshCommands.add(command.commandLine);
    return sshResponses(command);
  }

  @override
  Future<String?> locateExecutable(String name) async {
    locatedExecutables.add(name);
    return executablePaths[name];
  }

  @override
  Future<String?> locateLocalNpm() async => null;

  @override
  Future<String?> locateRemoteNpm(SshProfile profile) async => null;

  @override
  bool get isCancelled => false;
}
