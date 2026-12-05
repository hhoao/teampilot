/// One platform's binary distribution of an ACP adapter, as published in the
/// Agent Client Protocol registry.
final class AcpBinaryTarget {
  const AcpBinaryTarget({
    required this.archive,
    required this.cmd,
    this.args = const [],
    this.sha256,
  });

  /// Complete download URL. Never rebuild it from a naming convention: the
  /// registry's archive names do not always match its target keys
  /// (`linux-aarch64` publishes `...-linux-arm64.zip`).
  final String archive;

  /// Executable inside the archive, e.g. `./agy_acp_server.par`.
  final String cmd;

  final List<String> args;

  /// Hex digest of [archive]; null when the registry omits it.
  final String? sha256;
}

/// npm distribution of an ACP adapter.
final class AcpNpmDistribution {
  const AcpNpmDistribution({required this.package, this.args = const []});

  final String package;
  final List<String> args;
}

/// A published adapter release, resolved from the registry.
final class AcpAdapterRelease {
  const AcpAdapterRelease({
    required this.id,
    required this.version,
    this.binaryTargets = const {},
    this.npm,
  });

  final String id;
  final String version;
  final Map<String, AcpBinaryTarget> binaryTargets;
  final AcpNpmDistribution? npm;
}

/// Outward seam for registry lookups.
///
/// Implementations may cache, throttle or fail. `null` means "no release
/// information"; callers fall back to their own pinned defaults.
abstract interface class AcpAdapterReleaseSource {
  Future<AcpAdapterRelease?> releaseFor(String registryId);
}

/// Registry target key for a host, or null when the pair is unsupported.
String? acpBinaryTargetKey({required String os, required String arch}) {
  if (os != 'linux' && os != 'darwin' && os != 'windows') return null;
  final normalizedArch = switch (arch) {
    'x64' || 'x86_64' => 'x86_64',
    'arm64' || 'aarch64' => 'aarch64',
    _ => null,
  };
  if (normalizedArch == null) return null;
  return '$os-$normalizedArch';
}

/// The binary target for a host, or null when the release does not publish it.
AcpBinaryTarget? selectBinaryTarget(
  AcpAdapterRelease release, {
  required String os,
  required String arch,
}) {
  final key = acpBinaryTargetKey(os: os, arch: arch);
  if (key == null) return null;
  return release.binaryTargets[key];
}
