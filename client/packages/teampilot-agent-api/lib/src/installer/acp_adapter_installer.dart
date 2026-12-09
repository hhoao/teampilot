import 'package:teampilot_agent_api/teampilot_agent_api.dart';


/// Neutral installer contract for a separate ACP adapter binary.
///
/// Adapters are not necessarily npm packages: Claude/Codex ship npm adapters
/// (see [NpmInstallerCapability]), while other CLIs ship a standalone binary
/// archive. Readiness UI and install jobs depend only on this contract so they
/// never need to know how an adapter is acquired.
abstract interface class AcpAdapterInstaller {
  /// Stable install-job target id, distinct from any agent identity value.
  /// Claude/Codex keep their existing static `jobTarget` field.
  String get adapterJobTarget;
  String get executableName;
  String get displayName;
  bool get supportsInstaller;
  Future<String?> resolveInstalledPath();

  /// Where the adapter's published latest version comes from.
  LatestVersionSource get latestVersionSource;

  /// Version of the installed adapter, or null when the installer cannot tell.
  /// Callers then probe the binary's `--version`.
  Future<String?> installedVersion();
  Future<CliInstallResult> install(CliInstallContext context);
}
