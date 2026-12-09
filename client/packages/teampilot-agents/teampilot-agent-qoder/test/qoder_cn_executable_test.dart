import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('CN executable identity and installer availability', () {
    const cap = QoderCnExecutableCapability();

    expect(cap.defaultExecutableName, 'qoderclicn');
    expect(cap.preferencesPathKey, 'qoder-cn');
    expect(cap.supportsInstaller, isTrue);
    expect(
      QoderCnExecutableCapability.installScript,
      'curl -fsSL https://qoder.com.cn/install | bash',
    );
    expect(
      QoderCnExecutableCapability.installPlatformScript.powershell,
      contains('qoder.com.cn/install.ps1'),
    );
    expect(
      QoderCnExecutableCapability.installPlatformScript.cmd,
      contains('qoder.com.cn/install.cmd'),
    );
  });

  test('remote locate probes qoderclicn', () async {
    var command = '';
    final path = await const QoderCnExecutableCapability().locateRemote((
      value,
    ) async {
      command = value;
      return const SshCommandResult(
        exitCode: 0,
        stdout: '/usr/local/bin/qoderclicn\n',
      );
    });

    expect(command, contains('qoderclicn'));
    expect(path, '/usr/local/bin/qoderclicn');
  });

  test('Qoder CN latest version source is the CN release manifest', () {
    final source = const QoderCnExecutableCapability().latestVersionSource;
    expect(source, isA<HttpLatestVersionSource>());
    final http = source as HttpLatestVersionSource;
    expect(
      http.uri.toString(),
      'https://static.qoder.com.cn/qoder-cli-cn/channels/manifest.json',
    );
    expect(http.jsonField, 'latest');
  });

  group('Windows local install', () {
    const home = r'C:\Users\alice';
    final binDir = p.windows.join(home, '.qoder-cn', 'bin', 'qoderclicn');
    final versionedExe = p.windows.join(binDir, 'qoderclicn-1.1.102.exe');

    test('local install leaves locating to the shared resolver', () async {
      final host = _QoderCnInstallHost(
        isWindows: true,
        executablePath: versionedExe,
      );
      final result =
          await QoderCnExecutableCapability(
            fs: _FakeFs(const {}),
            environment: const {'USERPROFILE': home},
          ).install(
            CliInstallContext(
              mode: CliInstallMode.local,
              host: host,
              hostEnvironment: HostExecutionEnvironment.resolve(
                isWindowsHost: true,
                storageMode: StorageBackendMode.native,
              ),
            ),
          );

      expect(result.success, isTrue);
      expect(result.executablePath, versionedExe);
      expect(host.pathLookups, ['qoderclicn']);
    });

    test('explains where the binary went when nothing resolves', () async {
      final result =
          await QoderCnExecutableCapability(
            fs: _FakeFs(const {}),
            environment: const {'USERPROFILE': home},
          ).install(
            CliInstallContext(
              mode: CliInstallMode.local,
              host: _QoderCnInstallHost(isWindows: true),
              hostEnvironment: HostExecutionEnvironment.resolve(
                isWindowsHost: true,
                storageMode: StorageBackendMode.native,
              ),
            ),
          );

      expect(result.success, isFalse);
      expect(result.message, contains('could not be located'));
      expect(result.message, contains(r'.qoder-cn\bin\qoderclicn'));
    });
  });

  test('launch executable prefers the user path, then discovery', () {
    final cap = QoderCnExecutableCapability(
      fs: _FakeFs({r'D:\qoder\qoderclicn.exe': ''}),
    );

    expect(
      cap.preferLaunchExecutable(
        userPath: r'D:\qoder\qoderclicn.exe',
        discoveredPath: '/opt/qoderclicn',
      ),
      r'D:\qoder\qoderclicn.exe',
    );
    expect(
      cap.preferLaunchExecutable(
        userPath: '  ',
        discoveredPath: '/opt/qoderclicn',
      ),
      '/opt/qoderclicn',
    );
    // A bare command name is a deliberate override, not a stale file path.
    expect(
      cap.preferLaunchExecutable(
        userPath: 'qoderclicn',
        discoveredPath: '/opt/qoderclicn',
      ),
      'qoderclicn',
    );
  });

  test('a stale pinned version path falls back to discovery', () {
    // Upgrades rename the binary (`qoderclicn-<v>.exe`), so a stored path can
    // point at a version the installer already removed.
    final cap = QoderCnExecutableCapability(fs: _FakeFs(const {}));

    expect(
      cap.preferLaunchExecutable(
        userPath: r'D:\qoder\.qoder-cn\bin\qoderclicn\qoderclicn-1.0.0.exe',
        discoveredPath:
            r'D:\qoder\.qoder-cn\bin\qoderclicn\qoderclicn-1.1.102.exe',
      ),
      r'D:\qoder\.qoder-cn\bin\qoderclicn\qoderclicn-1.1.102.exe',
    );
  });
}

final class _FakeFs implements QoderCnFileSystem {
  _FakeFs(this._files);

  final Map<String, String> _files;

  @override
  bool fileExists(String path) => _files.containsKey(path);

  @override
  String? readText(String path) => _files[path];

  @override
  List<String> listFileNames(String dirPath) => const [];
}

/// Local install host: the official script succeeds, PATH lookup finds nothing.
final class _QoderCnInstallHost implements CliInstallerHost {
  _QoderCnInstallHost({required this.isWindows, this.executablePath});

  final List<String> pathLookups = [];

  /// What the shared resolver hands back after install; `null` means nothing.
  final String? executablePath;

  @override
  final bool isWindows;

  @override
  HostExecutionEnvironment get hostEnvironment =>
      HostExecutionEnvironment.resolve(
        isWindowsHost: isWindows,
        storageMode: StorageBackendMode.native,
      );

  @override
  HostScriptRunner get scriptRunner => hostEnvironment.scriptRunner;

  @override
  void report(CliInstallPhase phase, {String? detail}) {}

  @override
  Future<CliInstallerCommandResult> runLocal(
    CliInstallerCommand command, {
    required CliInstallPhase phase,
    bool streamOutput = false,
  }) async => const CliInstallerCommandResult(exitCode: 0);

  @override
  Future<CliInstallerCommandResult> runLocalScript(
    PlatformScript script, {
    required CliInstallPhase phase,
    bool streamOutput = false,
  }) async => const CliInstallerCommandResult(exitCode: 0);

  @override
  Future<CliInstallerCommandResult> runSsh(
    SshProfile profile,
    CliInstallerCommand command,
  ) async => const CliInstallerCommandResult(exitCode: 0);

  @override
  Future<String?> locateExecutable(String name) async {
    pathLookups.add(name);
    return executablePath;
  }

  @override
  Future<String?> locateLocalNpm() async => null;

  @override
  Future<String?> locateRemoteNpm(SshProfile profile) async => null;

  @override
  bool get isCancelled => false;
}
