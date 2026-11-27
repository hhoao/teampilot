import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/host/host_execution_environment.dart';
import 'package:teampilot/services/host/host_script_dialect.dart';
import 'package:teampilot/services/host/host_script_runner.dart';
import 'package:teampilot/services/storage/runtime_context.dart';

void main() {
  test('commandStringForScriptFile uses bash or powershell', () {
    final bashRunner = HostExecutionEnvironment.resolve(
      isWindowsHost: false,
      storageMode: StorageBackendMode.native,
    ).scriptRunner;
    expect(
      bashRunner.commandStringForScriptFile('/tmp/hooks/foo.sh'),
      'bash "/tmp/hooks/foo.sh"',
    );

    final psRunner = HostExecutionEnvironment.resolve(
      isWindowsHost: true,
      storageMode: StorageBackendMode.native,
    ).scriptRunner;
    expect(
      psRunner.commandStringForScriptFile(r'C:\hooks\foo.ps1'),
      r'powershell -NoProfile -ExecutionPolicy Bypass -File "C:\hooks\foo.ps1"',
    );
  });

  test('hookFileName adds extension', () {
    final runner = HostScriptRunner(
      HostExecutionEnvironment.resolve(
        isWindowsHost: true,
        storageMode: StorageBackendMode.native,
      ),
    );
    expect(runner.hookFileName('rtk-rewrite'), 'rtk-rewrite.ps1');
  });

  test('installerCommandForInline', () {
    final bashRunner = HostExecutionEnvironment.resolve(
      isWindowsHost: false,
      storageMode: StorageBackendMode.native,
    ).scriptRunner;
    final cmd = bashRunner.installerCommandForInline('echo hi');
    expect(cmd.executable, 'sh');
    expect(cmd.arguments, ['-c', 'echo hi']);
  });

  test('launcher overrides are used for inline and file commands', () {
    const bashEnv = HostExecutionEnvironment(
      dialect: HostScriptDialect.bash,
      isWindowsHost: true,
      storageMode: StorageBackendMode.native,
    );
    final bashRunner = HostScriptRunner(
      bashEnv,
      posixInlineShell: r'C:\Program Files\Git\bin\bash.exe',
      posixFileShell: r'C:\Program Files\Git\bin\bash.exe',
    );
    final inline = bashRunner.installerCommandForInline('echo hi');
    expect(inline.executable, r'C:\Program Files\Git\bin\bash.exe');
    expect(inline.arguments, ['-c', 'echo hi']);
    expect(
      bashRunner.commandStringForScriptFile(r'C:\hooks\foo.sh'),
      r'"C:\Program Files\Git\bin\bash.exe" "C:\hooks\foo.sh"',
    );

    const psEnv = HostExecutionEnvironment(
      dialect: HostScriptDialect.powershell,
      isWindowsHost: true,
      storageMode: StorageBackendMode.native,
    );
    final psRunner = HostScriptRunner(
      psEnv,
      powerShellExecutable: r'C:\Program Files\PowerShell\7\pwsh.exe',
    );
    final ps = psRunner.installerCommandForInline('Write-Output hi');
    expect(ps.executable, r'C:\Program Files\PowerShell\7\pwsh.exe');
    expect(ps.arguments, ['-NoProfile', '-Command', 'Write-Output hi']);
  });
}
