import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/binary_archive_installer.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';

import '../fake_cli_installer_host.dart';

void main() {
  test('exposes the neutral contract and pins the version', () {
    const installer = AntigravityAcpAdapterInstaller();
    expect(installer, isA<AcpAdapterInstaller>());
    expect(
      installer.adapterJobTarget,
      AntigravityAcpAdapterInstaller.jobTarget,
    );
    expect(
      installer.executableName,
      anyOf('agy_acp_server.par', 'agy_acp_server.exe'),
    );
    expect(installer.supportsInstaller, isTrue);
  });

  test('archive URL table covers all six targets', () {
    const base = 'https://dl.google.com/agy-extensions/releases';
    expect(
      antigravityAcpArchiveUrl('darwin-aarch64'),
      '$base/macos/agy-acp-server-1.5.2-darwin-arm64.zip',
    );
    expect(
      antigravityAcpArchiveUrl('darwin-x86_64'),
      '$base/macos/agy-acp-server-1.5.2-darwin-x86_64.zip',
    );
    expect(
      antigravityAcpArchiveUrl('linux-x86_64'),
      '$base/linux/agy-acp-server-1.5.2-linux-x86_64.zip',
    );
    expect(
      antigravityAcpArchiveUrl('linux-aarch64'),
      '$base/linux/agy-acp-server-1.5.2-linux-arm64.zip',
    );
    expect(
      antigravityAcpArchiveUrl('windows-x86_64'),
      '$base/windows/agy-acp-server-1.5.2-windows-x86_64.zip',
    );
    expect(
      antigravityAcpArchiveUrl('windows-aarch64'),
      '$base/windows/agy-acp-server-1.5.2-windows-arm64.zip',
    );
  });

  test('every mappable asset key has a pinned sha256', () {
    for (final os in ['darwin', 'linux', 'windows']) {
      for (final arch in ['x64', 'arm64']) {
        final key = acpBinaryTargetKey(os: os, arch: arch)!;
        final sha = antigravityAcpSha256[key];
        expect(sha, isNotNull, reason: 'missing sha256 for $key');
        expect(sha, matches(RegExp(r'^[0-9a-f]{64}$')));
      }
    }
  });

  test('executableName matches the pinned Unix/Windows adapter names', () {
    const installer = AntigravityAcpAdapterInstaller();
    expect(
      installer.executableName,
      Platform.isWindows ? 'agy_acp_server.exe' : 'agy_acp_server.par',
    );
    expect(
      installer.executableName,
      endsWith(Platform.isWindows ? '.exe' : '.par'),
    );
    expect(
      installer.latestVersionSource.latestVersion(const _NullIo()),
      completion(antigravityAcpVersion),
    );
  });

  test(
    'resolveInstalledPath is null without storage or without the file',
    () async {
      final root = await Directory.systemTemp.createTemp('agy-acp-resolve-');
      addTearDown(() => root.delete(recursive: true));
      const unconfigured = AntigravityAcpAdapterInstaller();
      expect(await unconfigured.resolveInstalledPath(), isNull);

      final storage = _storageAt(root.path);
      final installer = AntigravityAcpAdapterInstaller(storage: storage);
      expect(await installer.resolveInstalledPath(), isNull);

      final exe = File(
        storage.fs.pathContext.join(
          root.path,
          'toolchain',
          'antigravity-acp',
          antigravityAcpVersion,
          installer.executableName,
        ),
      );
      await exe.create(recursive: true);
      expect(await installer.resolveInstalledPath(), exe.path);
    },
  );

  test('installedVersion reads the version directory name', () async {
    final root = await Directory.systemTemp.createTemp('agy-acp-installed-');
    addTearDown(() => root.delete(recursive: true));
    final storage = _storageAt(root.path);
    final installer = AntigravityAcpAdapterInstaller(storage: storage);
    expect(await installer.installedVersion(), isNull);

    for (final version in ['1.4.3', '1.10.0', 'junk']) {
      await File(
        storage.fs.pathContext.join(
          root.path,
          'toolchain',
          'antigravity-acp',
          version,
          installer.executableName,
        ),
      ).create(recursive: true);
    }

    expect(await installer.installedVersion(), '1.10.0');
    expect(
      await installer.resolveInstalledPath(),
      storage.fs.pathContext.join(
        root.path,
        'toolchain',
        'antigravity-acp',
        '1.10.0',
        installer.executableName,
      ),
    );
  });

  test('ssh install probes, downloads, extracts, and returns the path', () async {
    final host = FakeCliInstallerHost(
      sshResponses: (command) {
        final line = command.commandLine;
        if (line.contains('uname -s')) {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: 'Linux\n',
          );
        }
        if (line.contains('uname -m')) {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: 'x86_64\n',
          );
        }
        return const CliInstallerCommandResult(
          exitCode: 0,
          stdout:
              '/home/dev/.local/share/teampilot/toolchain/antigravity-acp/1.4.3/agy_acp_server.par\n',
        );
      },
    );
    const installer = AntigravityAcpAdapterInstaller();
    final result = await installer.install(
      CliInstallContext(
        mode: CliInstallMode.ssh,
        host: host,
        hostEnvironment: host.hostEnvironment,
        sshProfile: const SshProfile(
          id: 'p1',
          name: 'box',
          host: 'example.invalid',
          username: 'dev',
        ),
      ),
    );
    expect(result.success, isTrue);
    expect(
      result.executablePath,
      '/home/dev/.local/share/teampilot/toolchain/antigravity-acp/1.4.3/agy_acp_server.par',
    );
    final script = host.sshCommands.last;
    expect(script, contains('linux-x86_64'));
    expect(script, contains(antigravityAcpSha256['linux-x86_64']!));
    expect(script, contains('chmod +x'));
  });

  test('local install downloads the pinned asset plus the sidecar', () async {
    final root = await Directory.systemTemp.createTemp('agy-acp-local-');
    addTearDown(() => root.delete(recursive: true));
    final storage = _storageAt(root.path);
    final downloads = <Uri>[];
    final shas = <String?>[];
    final host = _FakeHost();
    final installer = AntigravityAcpAdapterInstaller(
      storage: storage,
      binary: BinaryArchiveInstaller(
        fs: LocalFilesystem(),
        fetch: (uri, {expectedSha256, onProgress, isCancelled}) async {
          downloads.add(uri);
          shas.add(expectedSha256);
          final file = File('${root.path}/fake.zip');
          await file.writeAsBytes(const [0]);
          return file;
        },
        extract: ({required archive, required destDir}) async {
          await Directory(destDir).create(recursive: true);
          for (final name in _hostExecutables) {
            await File('$destDir/$name').writeAsBytes(const [1]);
          }
        },
        chmod: (_) async {},
      ),
    );

    final result = await installer.install(
      CliInstallContext(
        mode: CliInstallMode.local,
        host: host,
        hostEnvironment: host.hostEnvironment,
      ),
    );

    expect(result.success, isTrue);
    final exe = result.executablePath;
    expect(exe, isNotNull);
    expect(exe, endsWith(installer.executableName));
    final destDir = storage.fs.pathContext.dirname(exe!);
    expect(
      destDir,
      endsWith(
        storage.fs.pathContext.join('antigravity-acp', antigravityAcpVersion),
      ),
    );
    for (final name in _hostExecutables) {
      expect(File('$destDir/$name').existsSync(), isTrue, reason: name);
    }
    expect(await installer.resolveInstalledPath(), exe);

    expect(downloads, hasLength(1));
    final url = downloads.single;
    final arch = Platform.version.contains('arm64') ? 'aarch64' : 'x86_64';
    final expectedKey = '$_hostOs-$arch';
    expect(url.host, 'dl.google.com');
    expect(url.pathSegments[2], Platform.isMacOS ? 'macos' : _hostOs);
    expect(url.toString(), antigravityAcpArchiveUrl(expectedKey));
    expect(shas.single, antigravityAcpSha256[expectedKey]);
    expect(host.reported, contains(CliInstallPhase.downloading));
    expect(host.reported, isNot(contains(CliInstallPhase.installingCli)));
  });

  test('latestVersion prefers the registry release', () async {
    final source = _FakeReleases(_release());
    final installer = AntigravityAcpAdapterInstaller(releases: source);
    expect(
      await installer.latestVersionSource.latestVersion(const _NullIo()),
      '9.9.9',
    );
    expect(source.requested, ['antigravity-acp']);
  });

  test('latestVersion falls back to the pinned version', () async {
    final installer = AntigravityAcpAdapterInstaller(
      releases: _FakeReleases(null),
    );
    expect(
      await installer.latestVersionSource.latestVersion(const _NullIo()),
      antigravityAcpVersion,
    );
  });

  test('local install uses the registry archive and checksum', () async {
    final root = await Directory.systemTemp.createTemp('agy-acp-registry-');
    addTearDown(() => root.delete(recursive: true));
    final storage = _storageAt(root.path);
    final downloads = <Uri>[];
    final shas = <String?>[];
    final installer = AntigravityAcpAdapterInstaller(
      storage: storage,
      releases: _FakeReleases(_release()),
      binary: BinaryArchiveInstaller(
        fs: LocalFilesystem(),
        fetch: (uri, {expectedSha256, onProgress, isCancelled}) async {
          downloads.add(uri);
          shas.add(expectedSha256);
          final file = File('${root.path}/fake.zip');
          await file.writeAsBytes(const [0]);
          return file;
        },
        extract: ({required archive, required destDir}) async {
          await Directory(destDir).create(recursive: true);
          for (final name in _hostExecutables) {
            await File('$destDir/$name').writeAsBytes(const [1]);
          }
        },
        chmod: (_) async {},
      ),
    );

    final result = await installer.install(
      CliInstallContext(
        mode: CliInstallMode.local,
        host: _FakeHost(),
        hostEnvironment: _FakeHost().hostEnvironment,
      ),
    );

    expect(result.success, isTrue);
    expect(downloads.single.toString(), 'https://example.test/registry.zip');
    expect(shas.single, 'ff');
    expect(
      result.executablePath,
      contains(
        storage.fs.pathContext.join('antigravity-acp', '9.9.9'),
      ),
    );
    expect(await installer.installedVersion(), '9.9.9');
  });

  test('install fails closed when the release has no checksum', () async {
    final root = await Directory.systemTemp.createTemp('agy-acp-nosha-');
    addTearDown(() => root.delete(recursive: true));
    final storage = _storageAt(root.path);
    final installer = AntigravityAcpAdapterInstaller(
      storage: storage,
      releases: _FakeReleases(_release(sha256: null)),
      binary: BinaryArchiveInstaller(
        fs: LocalFilesystem(),
        fetch: (uri, {expectedSha256, onProgress, isCancelled}) async =>
            File('${root.path}/never.zip'),
        extract: ({required archive, required destDir}) async {},
        chmod: (_) async {},
      ),
    );

    final result = await installer.install(
      CliInstallContext(
        mode: CliInstallMode.local,
        host: _FakeHost(),
        hostEnvironment: _FakeHost().hostEnvironment,
      ),
    );

    expect(result.success, isFalse);
    expect(result.message, contains('checksum'));
  });

  test('install fails closed when the release has no platform target', () async {
    final root = await Directory.systemTemp.createTemp('agy-acp-notarget-');
    addTearDown(() => root.delete(recursive: true));
    final storage = _storageAt(root.path);
    var fetches = 0;
    final installer = AntigravityAcpAdapterInstaller(
      storage: storage,
      releases: _FakeReleases(
        const AcpAdapterRelease(
          id: 'antigravity-acp',
          version: '9.9.9',
          binaryTargets: {},
        ),
      ),
      binary: BinaryArchiveInstaller(
        fs: LocalFilesystem(),
        fetch: (uri, {expectedSha256, onProgress, isCancelled}) async {
          fetches++;
          return File('${root.path}/never.zip');
        },
        extract: ({required archive, required destDir}) async {},
        chmod: (_) async {},
      ),
    );

    final result = await installer.install(
      CliInstallContext(
        mode: CliInstallMode.local,
        host: _FakeHost(),
        hostEnvironment: _FakeHost().hostEnvironment,
      ),
    );

    expect(result.success, isFalse);
    expect(result.message, contains('does not publish'));
    expect(fetches, 0);
  });

  test('ssh install uses the registry version, url, and checksum', () async {
    final host = FakeCliInstallerHost(
      sshResponses: (command) {
        final line = command.commandLine;
        if (line.contains('uname -s')) {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: 'Linux\n',
          );
        }
        if (line.contains('uname -m')) {
          return const CliInstallerCommandResult(
            exitCode: 0,
            stdout: 'x86_64\n',
          );
        }
        return const CliInstallerCommandResult(
          exitCode: 0,
          stdout:
              '/home/dev/.local/share/teampilot/toolchain/antigravity-acp/9.9.9/agy_acp_server.par\n',
        );
      },
    );
    final installer = AntigravityAcpAdapterInstaller(
      releases: _FakeReleases(_release(key: 'linux-x86_64')),
    );
    final result = await installer.install(
      CliInstallContext(
        mode: CliInstallMode.ssh,
        host: host,
        hostEnvironment: host.hostEnvironment,
        sshProfile: const SshProfile(
          id: 'p1',
          name: 'box',
          host: 'example.invalid',
          username: 'dev',
        ),
      ),
    );

    expect(result.success, isTrue);
    final script = host.sshCommands.last;
    expect(script, contains('antigravity-acp/9.9.9'));
    expect(script, contains('registry.zip'));
    expect(script, contains('ff'));
  });
}

final class _FakeReleases implements AcpAdapterReleaseSource {
  _FakeReleases(this.release);

  final AcpAdapterRelease? release;
  final requested = <String>[];

  @override
  Future<AcpAdapterRelease?> releaseFor(String registryId) async {
    requested.add(registryId);
    return release;
  }
}

final class _NullIo implements LatestVersionIo {
  const _NullIo();

  @override
  Future<String?> npmView(String package) async => null;

  @override
  Future<String?> httpGetText(Uri uri) async => null;
}

AcpAdapterRelease _release({
  String version = '9.9.9',
  String? sha256 = 'ff',
  String archive = 'https://example.test/registry.zip',
  String? key,
}) => AcpAdapterRelease(
  id: 'antigravity-acp',
  version: version,
  binaryTargets: {
    key ?? _hostKey: AcpBinaryTarget(
      archive: archive,
      cmd: './agy_acp_server.par',
      sha256: sha256,
    ),
  },
);

HomeStorage _storageAt(String root) => HomeStorage.forTesting(
  filesystem: LocalFilesystem(),
  paths: AppPaths(root),
);

String get _hostOs =>
    Platform.isWindows ? 'windows' : (Platform.isMacOS ? 'darwin' : 'linux');

String get _hostKey =>
    '$_hostOs-${Platform.version.contains('arm64') ? 'aarch64' : 'x86_64'}';

/// The `.par` plus its `localharness_external` sidecar (the adapter cannot
/// open a session without the sidecar next to it).
List<String> get _hostExecutables => [
  Platform.isWindows ? 'agy_acp_server.exe' : 'agy_acp_server.par',
  Platform.isWindows ? 'localharness_external.exe' : 'localharness_external',
];

final class _FakeHost implements CliInstallerHost {
  final reported = <CliInstallPhase>[];

  @override
  HostExecutionEnvironment get hostEnvironment =>
      HostExecutionEnvironment.resolve(
        isWindowsHost: Platform.isWindows,
        storageMode: StorageBackendMode.native,
      );

  @override
  bool get isWindows => Platform.isWindows;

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
  }) async => const CliInstallerCommandResult(exitCode: 1);

  @override
  Future<CliInstallerCommandResult> runSsh(
    SshProfile profile,
    CliInstallerCommand command,
  ) async => const CliInstallerCommandResult(exitCode: 1);

  @override
  Future<String?> locateExecutable(String name) async => null;

  @override
  Future<String?> locateLocalNpm() async => null;

  @override
  Future<String?> locateRemoteNpm(SshProfile profile) async => null;

  @override
  bool get isCancelled => false;
}
