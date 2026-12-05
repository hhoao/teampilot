import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show PathAddressing, PathDialect;

void main() {
  test('linux native → bash', () {
    final env = HostExecutionEnvironment.resolve(
      isWindowsHost: false,
      storageMode: StorageBackendMode.native,
    );
    expect(env.dialect, HostScriptDialect.bash);
  });

  test('windows native storage → powershell', () {
    final env = HostExecutionEnvironment.resolve(
      isWindowsHost: true,
      storageMode: StorageBackendMode.native,
    );
    expect(env.dialect, HostScriptDialect.powershell);
  });

  test('windows wsl storage → bash', () {
    final env = HostExecutionEnvironment.resolve(
      isWindowsHost: true,
      storageMode: StorageBackendMode.wsl,
    );
    expect(env.dialect, HostScriptDialect.bash);
  });

  test('ssh storage → bash', () {
    final env = HostExecutionEnvironment.resolve(
      isWindowsHost: true,
      storageMode: StorageBackendMode.ssh,
      forceRemoteUnix: true,
    );
    expect(env.dialect, HostScriptDialect.bash);
  });

  test('forceRemoteUnix → bash on windows native', () {
    final env = HostExecutionEnvironment.resolve(
      isWindowsHost: true,
      storageMode: StorageBackendMode.native,
      forceRemoteUnix: true,
    );
    expect(env.dialect, HostScriptDialect.bash);
  });

  test('windows native with Git Bash → bash scripts and msys paths', () {
    final env = HostExecutionEnvironment.resolve(
      isWindowsHost: true,
      storageMode: StorageBackendMode.native,
      configuredShell: r'C:\Program Files\Git\bin\bash.exe',
    );
    expect(env.dialect, HostScriptDialect.bash);
    expect(env.usesPosixExecution, isTrue);
    expect(env.addressing, PathAddressing.windows);
    expect(env.pathDialect, PathDialect.msys);
    expect(env.spellPath(r'C:\Users\haung\app'), '/c/Users/haung/app');
  });

  test('windows native with Auto shell → windows dialect', () {
    final env = HostExecutionEnvironment.resolve(
      isWindowsHost: true,
      storageMode: StorageBackendMode.native,
    );
    expect(env.pathDialect, PathDialect.windows);
    expect(env.spellPath(r'C:\Users\haung'), r'C:\Users\haung');
  });

  test('windows wsl storage keeps wsl dialect even with Git Bash configured', () {
    final env = HostExecutionEnvironment.resolve(
      isWindowsHost: true,
      storageMode: StorageBackendMode.wsl,
      configuredShell: r'C:\Program Files\Git\bin\bash.exe',
    );
    expect(env.pathDialect, PathDialect.wsl);
    expect(env.spellPath(r'C:\Users\haung'), '/mnt/c/Users/haung');
  });

  test('posix host always speaks posix', () {
    final env = HostExecutionEnvironment.resolve(
      isWindowsHost: false,
      storageMode: StorageBackendMode.native,
      configuredShell: '/bin/zsh',
    );
    expect(env.addressing, PathAddressing.posix);
    expect(env.pathDialect, PathDialect.posix);
    expect(env.spellPath('/home/me'), '/home/me');
  });
}
