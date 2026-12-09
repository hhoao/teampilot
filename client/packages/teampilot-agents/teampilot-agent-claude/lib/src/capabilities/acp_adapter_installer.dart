import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// In-app npm installer for the Claude ACP adapter
/// (`@agentclientprotocol/claude-agent-acp`).
///
/// The adapter is a separate binary from `claude`; this never touches
/// `ClaudeExecutableCapability.npmPackage`. Installs are user-initiated from
/// the Claude ACP settings row only — connect never installs.
final class ClaudeAcpAdapterInstaller extends NpmInstallerCapability {
  const ClaudeAcpAdapterInstaller({this.releases});

  static const package = '@agentclientprotocol/claude-agent-acp';

  /// Install-job target id (kept distinct from any agent identity value).
  static const jobTarget = 'adapter:claude-agent-acp';

  /// Registry id published by the Agent Client Protocol registry.
  static const registryId = 'claude-acp';

  final AcpAdapterReleaseSource? releases;

  @override
  String get npmPackage => package;

  @override
  String get executableName => 'claude-agent-acp';

  @override
  String get displayName => 'Claude ACP adapter';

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
String locateClaudeAcpAdapter({
  Map<String, String>? environment,
  bool Function(String path)? fileExists,
  bool? isWindows,
}) {
  return locateAcpAdapter(
    name: 'claude-agent-acp',
    environment: environment,
    fileExists: fileExists,
    isWindows: isWindows,
  );
}
