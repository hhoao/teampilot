import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/platform_script.dart';
import 'package:teampilot/services/cli/platform_script_resolver.dart';
import 'package:teampilot/services/host/host_execution_environment.dart';
import 'package:teampilot/services/host/host_interactive_shell.dart';
import 'package:teampilot/services/host/host_interactive_shell_kind.dart';
import 'package:teampilot/services/storage/runtime_context.dart';

HostExecutionEnvironment _env({required bool windows}) =>
    HostExecutionEnvironment.resolve(
      isWindowsHost: windows,
      storageMode: StorageBackendMode.native,
    );

HostInteractiveShellSpec _shell(
  String executable,
  HostInteractiveShellKind kind,
) => HostInteractiveShellSpec(executable: executable, kind: kind);

const _script = PlatformScript(
  posix: 'echo posix',
  powershell: 'Write-Output ps',
);

void main() {
  test('unix always resolves posix through sh -c', () {
    final resolved = PlatformScriptResolver(
      environment: _env(windows: false),
    ).resolve(_script);
    expect(resolved.dialect, ScriptDialect.posix);
    expect(resolved.command.executable, 'sh');
    expect(resolved.command.arguments, ['-c', 'echo posix']);
  });

  test('windows auto resolves powershell', () {
    final resolved = PlatformScriptResolver(
      environment: _env(windows: true),
      powerShellExecutable: ({required preferPwsh}) =>
          (path: 'powershell.exe', isPwsh: false),
    ).resolve(_script);
    expect(resolved.dialect, ScriptDialect.powershell);
    expect(resolved.command.executable, 'powershell.exe');
    expect(resolved.command.arguments, [
      '-NoProfile',
      '-Command',
      'Write-Output ps',
    ]);
  });

  test('pwsh selection falls back to powershell with a fallback marker', () {
    final resolved = PlatformScriptResolver(
      environment: _env(windows: true),
      shell: _shell('pwsh.exe', HostInteractiveShellKind.pwsh),
      powerShellExecutable: ({required preferPwsh}) =>
          (path: 'powershell.exe', isPwsh: false),
    ).resolve(_script);
    expect(resolved.fallback, ScriptFallback.pwshToPowerShell);
    expect(resolved.command.executable, 'powershell.exe');
  });

  test('cmd without a cmd body falls back to powershell', () {
    final resolved = PlatformScriptResolver(
      environment: _env(windows: true),
      shell: _shell('cmd.exe', HostInteractiveShellKind.cmd),
      powerShellExecutable: ({required preferPwsh}) =>
          (path: 'powershell.exe', isPwsh: false),
    ).resolve(_script);
    expect(resolved.fallback, ScriptFallback.cmdToPowerShell);
  });

  test('cmd with a cmd body runs cmd /C', () {
    final resolved =
        PlatformScriptResolver(
          environment: _env(windows: true),
          shell: _shell('cmd.exe', HostInteractiveShellKind.cmd),
        ).resolve(
          const PlatformScript(
            posix: 'echo posix',
            powershell: 'Write-Output ps',
            cmd: 'echo cmd',
          ),
        );
    expect(resolved.dialect, ScriptDialect.cmd);
    expect(resolved.command.executable, 'cmd');
    expect(resolved.command.arguments, ['/C', 'echo cmd']);
  });

  test('git bash on windows runs the posix body with bash -c', () {
    final resolved = PlatformScriptResolver(
      environment: _env(windows: true),
      shell: _shell(
        r'C:\Program Files\Git\bin\bash.exe',
        HostInteractiveShellKind.bash,
      ),
    ).resolve(_script);
    expect(resolved.dialect, ScriptDialect.posix);
    expect(resolved.command.executable, r'C:\Program Files\Git\bin\bash.exe');
    expect(resolved.command.arguments, ['-c', 'echo posix']);
  });

  test('missing powershell and cmd bodies fail explicitly', () {
    expect(
      () => PlatformScriptResolver(
        environment: _env(windows: true),
      ).resolve(const PlatformScript(posix: 'echo posix')),
      throwsA(isA<PlatformScriptUnavailable>()),
    );
  });
}
