import 'dart:io';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Pinned Antigravity ACP adapter release (`agy_acp_server`).
///
/// Registry discovery supersedes this for online installs; the constant stays
/// as the offline baseline.
const antigravityAcpVersion = '1.5.2';

/// Asset key for the pinned release, e.g. `linux-x86_64`.
///
/// Anything that is not `arm64`/`aarch64` maps to the x86_64 asset: the adapter
/// is the same binary for both macOS/Linux/Windows x86_64 hosts and no other
/// arch exists in the catalog.
String antigravityAcpAssetKey({required String os, required String arch}) {
  final a = (arch == 'arm64' || arch == 'aarch64') ? 'aarch64' : 'x86_64';
  return '$os-$a';
}

/// Published SHA-256 per asset key (from the 1.5.2 release).
const antigravityAcpSha256 = <String, String>{
  'darwin-aarch64':
      '123a16d5c40a8ac99e20f01a62b68dd860fd96b1c528dfb8eaa37ca8733d4845',
  'darwin-x86_64':
      '92addb5580577b5356d35484d72d1a113d9c5312ad766bcb304983aa8e3fbb06',
  'linux-x86_64':
      '99dd8612450805011619d7b8447ce374c289e00549d8557f36790e1dd6256852',
  'linux-aarch64':
      'e729e05ef54ef0763e48900032466b47fa7c9939cde257f93ba49410ab577acb',
  'windows-x86_64':
      '5cbadd4f4df698572473d8890fc26ec2dc1724501f06e3a963941daec2bd21d6',
  'windows-aarch64':
      '8a4b2ea8df2ffefae33309348752e9119d21a6d36090c0eb48631c2e8f5781ab',
};

/// Complete download URLs for the pinned release.
///
/// Literal URLs, not `$os-$arch` composition: 1.5.x names the arm64 archives
/// `*-arm64.zip` while the registry target key stays `*-aarch64`.
const antigravityAcpArchiveUrls = <String, String>{
  'darwin-aarch64':
      'https://dl.google.com/agy-extensions/releases/macos/agy-acp-server-1.5.2-darwin-arm64.zip',
  'darwin-x86_64':
      'https://dl.google.com/agy-extensions/releases/macos/agy-acp-server-1.5.2-darwin-x86_64.zip',
  'linux-x86_64':
      'https://dl.google.com/agy-extensions/releases/linux/agy-acp-server-1.5.2-linux-x86_64.zip',
  'linux-aarch64':
      'https://dl.google.com/agy-extensions/releases/linux/agy-acp-server-1.5.2-linux-arm64.zip',
  'windows-x86_64':
      'https://dl.google.com/agy-extensions/releases/windows/agy-acp-server-1.5.2-windows-x86_64.zip',
  'windows-aarch64':
      'https://dl.google.com/agy-extensions/releases/windows/agy-acp-server-1.5.2-windows-arm64.zip',
};

/// Download URL for [assetKey].
String antigravityAcpArchiveUrl(String assetKey) =>
    antigravityAcpArchiveUrls[assetKey]!;

/// Downloads the pinned Antigravity ACP adapter archive into app data.
///
/// Local installs only: the adapter is a host executable, so an SSH target
/// would need a remote download path that does not exist yet. Readiness UI and
/// install jobs depend on [AcpAdapterInstaller] only.
final class AntigravityAcpAdapterInstaller implements AcpAdapterInstaller {
  const AntigravityAcpAdapterInstaller({
    this.storage,
    this.binary,
    this.releases,
  });

  /// Install-job target id (kept distinct from any agent identity value).
  static const jobTarget = 'adapter:antigravity-acp';

  /// Registry id published by the Agent Client Protocol registry.
  static const registryId = 'antigravity-acp';

  final AgentHomeStorage? storage;
  final AgentBinaryArchiveInstaller? binary;
  final AcpAdapterReleaseSource? releases;

  @override
  String get adapterJobTarget => jobTarget;

  @override
  String get executableName => _exeName();

  @override
  String get displayName => 'Antigravity ACP adapter';

  @override
  bool get supportsInstaller => true;

  Future<CliInstallResult> _installSsh(
    CliInstallContext context,
    AcpAdapterRelease? release,
  ) async {
    final profile = context.sshProfile;
    if (profile == null) {
      return const CliInstallResult(
        success: false,
        message:
            'Select an SSH server before installing the Antigravity adapter.',
      );
    }

    Future<CliInstallerCommandResult> probe(String command) {
      return context.host.runSsh(
        profile,
        CliInstallerCommand.unixShellScript(command),
      );
    }

    final osResult = await probe('uname -s');
    final archResult = await probe('uname -m');
    if (osResult.exitCode != 0 || archResult.exitCode != 0) {
      return CliInstallResult(
        success: false,
        message: installerFailureMessage(
          'Remote Antigravity adapter probe failed',
          osResult.exitCode != 0 ? osResult : archResult,
        ),
      );
    }
    final os = switch (osResult.stdout.trim()) {
      'Linux' => 'linux',
      'Darwin' => 'darwin',
      _ => '',
    };
    final archRaw = archResult.stdout.trim();
    final arch = (archRaw == 'arm64' || archRaw == 'aarch64') ? 'arm64' : 'x64';
    if (os.isEmpty) {
      return CliInstallResult(
        success: false,
        message:
            'Remote Antigravity adapter only supports POSIX hosts; '
            'detected os=${osResult.stdout.trim()} arch=$archRaw.',
      );
    }
    final assetKey = acpBinaryTargetKey(os: os, arch: arch)!;
    final target = release == null
        ? null
        : selectBinaryTarget(release, os: os, arch: arch);
    if (release != null && target == null) {
      return CliInstallResult(
        success: false,
        message: 'Release ${release.version} does not publish $assetKey.',
      );
    }
    final sha = release == null
        ? antigravityAcpSha256[assetKey]
        : target?.sha256;
    if (sha == null || sha.isEmpty) {
      return const CliInstallResult(
        success: false,
        message: 'No checksum published for this platform; refusing to install.',
      );
    }
    final url = target?.archive ?? antigravityAcpArchiveUrl(assetKey);
    final version = release?.version ?? antigravityAcpVersion;

    final script =
        '''
set -eu
dest="\$HOME/.local/share/teampilot/toolchain/antigravity-acp/$version"
mkdir -p "\$dest"
tmp="\$(mktemp -d)"
trap 'rm -rf "\$tmp"' EXIT
if command -v curl >/dev/null 2>&1; then
  curl -fsSL '$url' -o "\$tmp/adapter.zip"
elif command -v wget >/dev/null 2>&1; then
  wget -q '$url' -O "\$tmp/adapter.zip"
else
  echo "curl or wget is required" >&2
  exit 1
fi
if command -v sha256sum >/dev/null 2>&1; then
  echo '$sha  \$tmp/adapter.zip' | sha256sum -c -
else
  echo '$sha  \$tmp/adapter.zip' | shasum -a 256 -c -
fi
if command -v unzip >/dev/null 2>&1; then
  unzip -oq "\$tmp/adapter.zip" -d "\$dest"
else
  python3 -m zipfile -e "\$tmp/adapter.zip" "\$dest"
fi
chmod +x "\$dest/agy_acp_server.par" "\$dest/localharness_external"
printf '%s\\n' "\$dest/agy_acp_server.par"
''';

    context.host.report(CliInstallPhase.downloading);
    final installed = await context.host.runSsh(
      profile,
      CliInstallerCommand.unixShellScript(script),
    );
    if (installed.exitCode != 0) {
      return CliInstallResult(
        success: false,
        message: installerFailureMessage(
          'Remote Antigravity adapter install failed',
          installed,
        ),
      );
    }
    context.host.report(CliInstallPhase.extracting);
    final lines = installed.stdout
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    final path = lines.isEmpty ? null : lines.last;
    return CliInstallResult(
      success: path != null,
      message: path == null
          ? 'Remote Antigravity adapter install did not report a path.'
          : 'Antigravity ACP adapter installed.',
      executablePath: path,
    );
  }

  @override
  Future<String?> installedVersion() async => (await _installed())?.version;

  Future<({String version, String path})?> _installed() async {
    final s = storage;
    if (s == null) return null;
    for (final version in await _installedVersions(s)) {
      final path = s.fs.pathContext.join(_installDirFor(s, version), _exeName());
      if ((await s.fs.stat(path)).isFile) return (version: version, path: path);
    }
    return null;
  }

  Future<List<String>> _installedVersions(AgentHomeStorage s) async {
    final root = s.fs.pathContext.join(
      s.rootPath,
      'toolchain',
      'antigravity-acp',
    );
    if (!(await s.fs.stat(root)).exists) return const [];
    final entries = await s.fs.listDir(root);
    final versions = entries
        .where((e) => e.isDirectory && _versionParts(e.name) != null)
        .map((e) => e.name)
        .toList();
    versions.sort((a, b) => _compareVersions(b, a));
    return versions;
  }

  List<int>? _versionParts(String name) {
    final nums = <int>[];
    for (final part in name.split('.')) {
      final value = int.tryParse(part);
      if (value == null) return null;
      nums.add(value);
    }
    return nums.isEmpty ? null : nums;
  }

  int _compareVersions(String a, String b) {
    final left = _versionParts(a)!;
    final right = _versionParts(b)!;
    final length = left.length > right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final l = i < left.length ? left[i] : 0;
      final r = i < right.length ? right[i] : 0;
      if (l != r) return l.compareTo(r);
    }
    return 0;
  }

  String _installDirFor(AgentHomeStorage s, String version) =>
      s.fs.pathContext.join(
        s.rootPath,
        'toolchain',
        'antigravity-acp',
        version,
      );

  /// Probe 1.4.3: the adapter is a Dart `.par` on Unix and a `.exe` on Windows.
  String _exeName() =>
      Platform.isWindows ? 'agy_acp_server.exe' : 'agy_acp_server.par';

  /// Sidecar the adapter loads next to itself; `session/new` fails without it.
  String _sidecarName() => Platform.isWindows
      ? 'localharness_external.exe'
      : 'localharness_external';

  @override
  Future<String?> resolveInstalledPath() async => (await _installed())?.path;

  @override
  Future<String?> latestVersion() async {
    final release = await releases?.releaseFor(registryId);
    return release?.version ?? antigravityAcpVersion;
  }

  @override
  Future<CliInstallResult> install(CliInstallContext context) async {
    final release = await releases?.releaseFor(registryId);
    if (context.mode == CliInstallMode.ssh) {
      return _installSsh(context, release);
    }
    return _installLocal(context, release);
  }

  Future<CliInstallResult> _installLocal(
    CliInstallContext context,
    AcpAdapterRelease? release,
  ) async {
    final s = storage;
    final installer = binary;
    if (s == null || installer == null) {
      return const CliInstallResult(
        success: false,
        message: 'Antigravity adapter installer is not configured.',
      );
    }
    final os = context.host.isWindows
        ? 'windows'
        : (Platform.isMacOS ? 'darwin' : 'linux');
    final arch = Platform.version.contains('arm64') ? 'arm64' : 'x64';
    final assetKey = acpBinaryTargetKey(os: os, arch: arch)!;
    final target = release == null
        ? null
        : selectBinaryTarget(release, os: os, arch: arch);
    if (release != null && target == null) {
      return CliInstallResult(
        success: false,
        message: 'Release ${release.version} does not publish $assetKey.',
      );
    }
    final sha = release == null
        ? antigravityAcpSha256[assetKey]
        : target?.sha256;
    if (sha == null || sha.isEmpty) {
      return const CliInstallResult(
        success: false,
        message: 'No checksum published for this platform; refusing to install.',
      );
    }
    final archiveUri = Uri.parse(
      target?.archive ?? antigravityAcpArchiveUrl(assetKey),
    );
    final version = release?.version ?? antigravityAcpVersion;
    final destDir = _installDirFor(s, version);

    context.host.report(CliInstallPhase.downloading);
    final path = await installer.install(
      archiveUri: archiveUri,
      sha256: sha,
      destDir: destDir,
      executableName: _exeName(),
      extraExecutables: [_sidecarName()],
      onProgress: (received, total) => context.host.report(
        CliInstallPhase.downloading,
        detail: total == null ? '$received bytes' : '$received/$total',
      ),
      isCancelled: () => context.host.isCancelled,
    );
    return CliInstallResult(
      success: true,
      message: 'Antigravity ACP adapter installed.',
      executablePath: path,
    );
  }
}
