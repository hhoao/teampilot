import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// In-app npm installer for the Codex ACP adapter
/// (`@agentclientprotocol/codex-acp`).
///
/// The adapter is a separate binary from `codex`; this never touches
/// `CodexExecutableCapability.npmPackage`. Installs are user-initiated from
/// the Codex ACP settings row only — connect never installs.
final class CodexAcpAdapterInstaller extends NpmInstallerCapability {
  const CodexAcpAdapterInstaller({this.releases});

  static const package = '@agentclientprotocol/codex-acp';

  /// Install-job target id (kept distinct from any agent identity value).
  static const jobTarget = 'adapter:codex-acp';

  /// Registry id published by the Agent Client Protocol registry.
  static const registryId = 'codex-acp';

  final AcpAdapterReleaseSource? releases;

  @override
  String get npmPackage => package;

  @override
  String get executableName => 'codex-acp';

  @override
  String get displayName => 'Codex ACP adapter';

  /// Registry-reported version, falling back to the npm package.
  @override
  LatestVersionSource get latestVersionSource => CascadeLatestVersionSource([
    DelegateLatestVersionSource(
      () async => (await releases?.releaseFor(registryId))?.version,
    ),
    const NpmLatestVersionSource(package),
  ]);
}

/// Resolves the adapter binary without installing anything.
///
/// Order: an absolute match on `PATH`, then `~/.local/bin`, then the
/// TeamPilot node prefix (`$HOME/.local/share/<app-data>/toolchain/node/current/bin`
/// — in-app npm installs land here), else the bare name (so a missing adapter
/// still fails closed at spawn with `acpLaunchFailedAdapter`).
String locateCodexAcpAdapter({
  Map<String, String>? environment,
  bool Function(String path)? fileExists,
  bool? isWindows,
}) {
  return locateAcpAdapter(
    name: 'codex-acp',
    environment: environment,
    fileExists: fileExists,
    isWindows: isWindows,
  );
}
