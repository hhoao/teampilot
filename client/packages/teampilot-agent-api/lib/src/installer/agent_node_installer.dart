import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'cli_installer_host.dart';
import 'installer_types.dart';
import 'npm_resolution.dart';

/// Node/npm bootstrap used by CLI installers.
abstract interface class AgentNodeInstaller {
  Future<LocalNpmResolution> resolveLocalNpm(CliInstallerHost host);

  Future<RemoteNpmResolution> resolveRemoteNpm(
    CliInstallerHost host,
    SshProfile profile,
  );

  CliInstallerCommand bootstrappedLocalPackageInstall({
    required HostScriptRunner runner,
    required String package,
  });

  CliInstallerCommand existingNpmPackageInstall({
    required bool isWindows,
    required String npmPath,
    required String package,
  });
}

/// Placeholder for contexts built only for typing (tests, dry runs).
///
/// Production always passes the host's real installer; touching this one means a
/// code path tried to bootstrap Node without wiring it.
final class UnavailableNodeInstaller implements AgentNodeInstaller {
  const UnavailableNodeInstaller();

  Never _missing() => throw UnsupportedError(
    'No AgentNodeInstaller was supplied for this CliInstallContext.',
  );

  @override
  Future<LocalNpmResolution> resolveLocalNpm(CliInstallerHost host) =>
      _missing();

  @override
  Future<RemoteNpmResolution> resolveRemoteNpm(
    CliInstallerHost host,
    SshProfile profile,
  ) => _missing();

  @override
  CliInstallerCommand bootstrappedLocalPackageInstall({
    required HostScriptRunner runner,
    required String package,
  }) => _missing();

  @override
  CliInstallerCommand existingNpmPackageInstall({
    required bool isWindows,
    required String npmPath,
    required String package,
  }) => _missing();
}
