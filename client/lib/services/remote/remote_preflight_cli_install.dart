import 'package:teampilot_common/agent_id.dart';
import '../../models/ssh_profile.dart';
import '../cli/cli_installer_service.dart';
import '../cli/remote_cli_installer.dart';
import '../cli/registry/capabilities/cli_executable_capability.dart';
import '../cli/registry/cli_tool_registry.dart';
import '../cli/registry/installer/acp_adapter_installer.dart';
import '../host/host_execution_environment.dart';

/// Runs the full remote CLI install path (npm locate → Node bootstrap →
/// `npm install -g`) over an existing [SshCommandRunner] during P3c preflight.
///
/// Reuses [CliInstallerService] with an injected [SshCliInstallRunner] so the
/// install shares the preflight SSH session instead of opening a second client.
RemoteInstallAction buildRemotePreflightCliInstall({
  required CliToolRegistry registry,
  required SshProfile profile,
  required AgentIdentityRef cli,
  String? Function()? preferredNodePath,
}) {
  return ({required run, required onProgress}) async {
    final installer = CliInstallerService(
      cliToolRegistry: registry,
      hostEnvironment: HostExecutionEnvironment.resolve(
        isWindowsHost: false,
        forceRemoteUnix: true,
      ),
      sshRunner: preflightSshInstallRunner(profile, run),
      sshClientFactory: null,
      preferredNodePath: preferredNodePath,
    );
    final result = await installer.install(
      cli: cli,
      mode: CliInstallMode.ssh,
      sshProfile: profile,
      onProgress: onProgress,
    );
    if (!result.success) {
      throw StateError(result.message);
    }
    final path = result.executablePath?.trim() ?? '';
    if (path.isEmpty) {
      throw StateError(
        '${cli.value} install finished but did not report an executable path.',
      );
    }
    return path;
  };
}

/// Remote install of a separate ACP adapter (npm package or standalone binary)
/// over an existing preflight [SshCommandRunner]. Twin of
/// [buildRemotePreflightCliInstall] for `CliInstallerService.installAdapter`.
RemoteInstallAction buildRemotePreflightAdapterInstall({
  required AcpAdapterInstaller installer,
  required SshProfile profile,
  String? Function()? preferredNodePath,
}) {
  return ({required run, required onProgress}) async {
    final service = CliInstallerService(
      hostEnvironment: HostExecutionEnvironment.resolve(
        isWindowsHost: false,
        forceRemoteUnix: true,
      ),
      sshRunner: preflightSshInstallRunner(profile, run),
      sshClientFactory: null,
      preferredNodePath: preferredNodePath,
    );
    final result = await service.installAdapter(
      installer: installer,
      mode: CliInstallMode.ssh,
      sshProfile: profile,
      onProgress: onProgress,
    );
    if (!result.success) {
      throw StateError(result.message);
    }
    final path = result.executablePath?.trim() ?? '';
    if (path.isEmpty) {
      throw StateError(
        '${installer.displayName} install finished but did not report an '
        'executable path.',
      );
    }
    return path;
  };
}

/// Human-readable label for logs / tests (UI uses [CliInstallPhase] + l10n).
String remoteCliInstallProgressLabel(CliInstallProgress progress) {
  final detail = progress.detail?.trim();
  return switch (progress.phase) {
    CliInstallPhase.checkingNpm => 'Checking remote npm',
    CliInstallPhase.bootstrappingNode => 'Bootstrapping Node.js on remote host',
    CliInstallPhase.installingCli =>
      detail == null || detail.isEmpty
          ? 'Installing CLI on remote host'
          : 'Installing $detail',
    CliInstallPhase.locatingExecutable => 'Locating remote CLI',
    CliInstallPhase.downloading => 'Downloading adapter',
    CliInstallPhase.extracting => 'Extracting adapter',
    CliInstallPhase.syncingRemoteWorkspace => 'Syncing remote workspace',
  };
}

/// Adapts preflight's [SshCommandRunner] to [CliInstallerService]'s SSH runner.
/// Transport edge: always send [CliInstallerCommand.commandLine].
SshCliInstallRunner preflightSshInstallRunner(
  SshProfile profile,
  SshCommandRunner run,
) {
  return (SshProfile sshProfile, CliInstallerCommand command) async {
    if (sshProfile.id != profile.id) {
      throw StateError('SSH profile mismatch during remote preflight install');
    }
    final result = await run(command.commandLine);
    return CliInstallerCommandResult(
      exitCode: result.exitCode,
      stdout: result.stdout,
      stderr: result.stderr,
    );
  };
}
