import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_doubao/teampilot_agent_doubao.dart';

void main() {
  test('local install writes the embedded script and marks it executable', () async {
    final dir = await Directory.systemTemp.createTemp('doubao-acp-');
    addTearDown(() => dir.delete(recursive: true));
    final installer = DoubaoAcpAdapterInstaller(binDirectory: dir.path);
    final result = await installer.install(
      CliInstallContext(
        mode: CliInstallMode.local,
        host: _Host(),
        hostEnvironment: _env,
      ),
    );
    final path = '${dir.path}${Platform.pathSeparator}doubao-acp';
    expect(result.success, isTrue);
    expect(result.executablePath, path);
    expect(File(path).readAsStringSync(), doubaoAcpScript);
    if (!Platform.isWindows) {
      final stat = File(path).statSync();
      expect(stat.mode & 0x49, isNonZero);
    }
    expect(await installer.resolveInstalledPath(), path);
  });

  test('remote install script round-trips the adapter bytes', () {
    final script = doubaoAcpRemoteInstallScript();
    final encoded = RegExp(
      r'b64decode\(\\"([A-Za-z0-9+/=]+)\\"\)',
    ).firstMatch(script)!.group(1)!;
    expect(utf8.decode(base64Decode(encoded)), doubaoAcpScript);
    expect(script, contains(".joinpath('.local','bin','doubao-acp')"));
  });

  test('ssh install reports the remote path', () async {
    final host = _Host(
      stdout: '/home/remote/.local/bin/doubao-acp\n',
    );
    final result = await const DoubaoAcpAdapterInstaller().install(
      CliInstallContext(
        mode: CliInstallMode.ssh,
        host: host,
        hostEnvironment: _env,
        sshProfile: const SshProfile(
          id: 'box',
          name: 'box',
          host: 'example.test',
          username: 'me',
        ),
      ),
    );
    expect(host.phase, CliInstallPhase.installingCli);
    expect(host.command?.executable, 'sh');
    expect(host.command?.arguments.first, '-c');
    expect(result.success, isTrue);
    expect(result.executablePath, '/home/remote/.local/bin/doubao-acp');
  });
}

const _env = HostExecutionEnvironment(
  dialect: HostScriptDialect.bash,
  isWindowsHost: false,
  storageMode: StorageBackendMode.native,
);

final class _Host implements CliInstallerHost {
  _Host({this.stdout = ''});

  final String stdout;
  CliInstallerCommand? command;
  CliInstallPhase? phase;

  @override
  HostExecutionEnvironment get hostEnvironment => _env;

  @override
  HostScriptRunner get scriptRunner => const HostScriptRunner(_env);

  @override
  bool get isWindows => false;

  @override
  bool get isCancelled => false;

  @override
  void report(CliInstallPhase phase, {String? detail}) {
    this.phase = phase;
  }

  @override
  Future<CliInstallerCommandResult> runSsh(
    SshProfile profile,
    CliInstallerCommand command,
  ) async {
    this.command = command;
    return CliInstallerCommandResult(exitCode: 0, stdout: stdout);
  }

  @override
  Future<CliInstallerCommandResult> runLocal(
    CliInstallerCommand command, {
    required CliInstallPhase phase,
    bool streamOutput = false,
  }) => Future.error(UnimplementedError());

  @override
  Future<CliInstallerCommandResult> runLocalScript(
    PlatformScript script, {
    required CliInstallPhase phase,
    bool streamOutput = false,
  }) => Future.error(UnimplementedError());

  @override
  Future<String?> locateExecutable(String name) async => null;

  @override
  Future<String?> locateLocalNpm() async => null;

  @override
  Future<String?> locateRemoteNpm(SshProfile profile) async => null;
}
