import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart';

void main() {
  group('CursorExecutableCapability Termux', () {
    test('skips curl install on Termux when binary missing', () async {
      final host = _FakeHost(termux: true, locatePath: null);
      final result = await const CursorExecutableCapability().install(
        CliInstallContext(
          mode: CliInstallMode.ssh,
          node: TeampilotNodeInstall.standard,
          host: host,
          hostEnvironment: HostExecutionEnvironment.resolve(
            isWindowsHost: false,
            storageMode: StorageBackendMode.native,
          ),
          sshProfile: const SshProfile(
            id: 'termux',
            name: 'Termux',
            host: '127.0.0.1',
            username: 'u0_a1',
          ),
        ),
      );
      expect(result.success, isFalse);
      expect(
        result.message,
        CursorExecutableCapability.termuxUnsupportedMessage,
      );
      expect(host.ranCurlInstall, isFalse);
    });

    test('returns existing cursor-agent on Termux without curl', () async {
      final host = _FakeHost(
        termux: true,
        locatePath: '/data/data/com.termux/files/usr/bin/cursor-agent',
      );
      final result = await const CursorExecutableCapability().install(
        CliInstallContext(
          mode: CliInstallMode.ssh,
          node: TeampilotNodeInstall.standard,
          host: host,
          hostEnvironment: HostExecutionEnvironment.resolve(
            isWindowsHost: false,
            storageMode: StorageBackendMode.native,
          ),
          sshProfile: const SshProfile(
            id: 'termux',
            name: 'Termux',
            host: '127.0.0.1',
            username: 'u0_a1',
          ),
        ),
      );
      expect(result.success, isTrue);
      expect(result.executablePath, host.locatePath);
      expect(host.ranCurlInstall, isFalse);
    });
  });

  group('CursorExecutableCapability glibc', () {
    test('skips curl install when remote glibc is below 2.28', () async {
      final host = _FakeHost(termux: false, locatePath: null, glibc: '2.17');
      final result = await const CursorExecutableCapability().install(
        CliInstallContext(
          mode: CliInstallMode.ssh,
          node: TeampilotNodeInstall.standard,
          host: host,
          hostEnvironment: HostExecutionEnvironment.resolve(
            isWindowsHost: false,
            storageMode: StorageBackendMode.native,
          ),
          sshProfile: const SshProfile(
            id: 'centos7',
            name: 'CentOS 7',
            host: '10.0.0.8',
            username: 'root',
          ),
        ),
      );
      expect(result.success, isFalse);
      expect(result.message, contains('glibc'));
      expect(result.message, contains('2.17'));
      expect(result.message, contains('2.28'));
      expect(host.ranCurlInstall, isFalse);
      expect(host.ranGlibcProbe, isTrue);
    });

    test('installs via curl when remote glibc is 2.28+', () async {
      final host = _FakeHost(
        termux: false,
        locatePath: '/root/.local/bin/cursor-agent',
        glibc: '2.28',
      );
      final result = await const CursorExecutableCapability().install(
        CliInstallContext(
          mode: CliInstallMode.ssh,
          node: TeampilotNodeInstall.standard,
          host: host,
          hostEnvironment: HostExecutionEnvironment.resolve(
            isWindowsHost: false,
            storageMode: StorageBackendMode.native,
          ),
          sshProfile: const SshProfile(
            id: 'ubuntu',
            name: 'Ubuntu',
            host: '10.0.0.9',
            username: 'root',
          ),
        ),
      );
      expect(result.success, isTrue, reason: result.message);
      expect(result.executablePath, '/root/.local/bin/cursor-agent');
      expect(host.ranGlibcProbe, isTrue);
      expect(host.ranCurlInstall, isTrue);
    });
  });
}

final class _FakeHost implements CliInstallerHost {
  _FakeHost({required this.termux, required this.locatePath, this.glibc});

  final bool termux;
  final String? locatePath;
  final String? glibc;
  var ranCurlInstall = false;
  var ranGlibcProbe = false;

  @override
  HostExecutionEnvironment get hostEnvironment =>
      HostExecutionEnvironment.resolve(
        isWindowsHost: false,
        storageMode: StorageBackendMode.native,
      );

  @override
  bool get isWindows => false;

  @override
  HostScriptRunner get scriptRunner => hostEnvironment.scriptRunner;

  @override
  void report(CliInstallPhase phase, {String? detail}) {}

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
  ) async {
    final line = command.commandLine;
    if (line.contains('TERMUX=')) {
      return CliInstallerCommandResult(
        exitCode: 0,
        stdout: termux ? 'TERMUX=1\n' : 'TERMUX=0\n',
      );
    }
    if (line.contains('ldd --version') && line.contains('GLIBC=')) {
      ranGlibcProbe = true;
      final version = glibc ?? '2.31';
      return CliInstallerCommandResult(exitCode: 0, stdout: 'GLIBC=$version\n');
    }
    if (line.contains('curl') && line.contains('cursor.com/install')) {
      ranCurlInstall = true;
      return const CliInstallerCommandResult(exitCode: 0);
    }
    if (line.contains('cursor-agent') || line.contains('command -v')) {
      if (locatePath == null) {
        return const CliInstallerCommandResult(exitCode: 1);
      }
      return CliInstallerCommandResult(exitCode: 0, stdout: '$locatePath\n');
    }
    return const CliInstallerCommandResult(exitCode: 0);
  }

  @override
  Future<String?> locateExecutable(String name) async => null;

  @override
  Future<String?> locateLocalNpm() async => null;

  @override
  Future<String?> locateRemoteNpm(SshProfile profile) async => null;

  @override
  bool get isCancelled => false;
}
