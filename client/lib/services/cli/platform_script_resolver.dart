import '../host/host_execution_environment.dart';
import '../host/host_interactive_shell.dart';
import '../host/host_interactive_shell_kind.dart';
import '../host/power_shell_executable.dart';
import 'installer_types.dart';
import 'platform_script.dart';

typedef PowerShellExecutableResolver =
    PowerShellExecutable? Function({required bool preferPwsh});

/// Picks a script dialect and launcher for the local host.
///
/// The resolver is pure: filesystem probes are injected through
/// [powerShellExecutable] in tests. It never silently changes language: a
/// missing variant throws [PlatformScriptUnavailable].
final class PlatformScriptResolver {
  const PlatformScriptResolver({
    required this.environment,
    this.shell,
    this.powerShellExecutable,
    this.posixInlineShell = 'sh',
  });

  final HostExecutionEnvironment environment;

  /// The user's configured default terminal. Null means auto/system default.
  final HostInteractiveShellSpec? shell;

  final PowerShellExecutableResolver? powerShellExecutable;
  final String posixInlineShell;

  ResolvedPlatformScript resolve(PlatformScript script) {
    if (!environment.isWindowsHost) {
      return ResolvedPlatformScript(
        command: CliInstallerCommand(posixInlineShell, ['-c', script.posix]),
        dialect: ScriptDialect.posix,
      );
    }

    final kind = shell?.kind ?? HostInteractiveShellKind.unknown;
    switch (kind) {
      case HostInteractiveShellKind.bash:
      case HostInteractiveShellKind.zsh:
      case HostInteractiveShellKind.fish:
        final executable = kind == HostInteractiveShellKind.bash
            ? shell!.executable
            : posixInlineShell;
        return ResolvedPlatformScript(
          command: CliInstallerCommand(executable, ['-c', script.posix]),
          dialect: ScriptDialect.posix,
        );
      case HostInteractiveShellKind.cmd:
        final cmdBody = script.cmd?.trim() ?? '';
        if (cmdBody.isNotEmpty) {
          return ResolvedPlatformScript(
            command: CliInstallerCommand('cmd', ['/C', cmdBody]),
            dialect: ScriptDialect.cmd,
          );
        }
        return _powershell(
          script,
          preferPwsh: false,
          fallback: ScriptFallback.cmdToPowerShell,
        );
      case HostInteractiveShellKind.powershell:
        return _powershell(script, preferPwsh: false);
      case HostInteractiveShellKind.pwsh:
        return _powershell(script, preferPwsh: true);
      case HostInteractiveShellKind.unknown:
        return _powershell(script, preferPwsh: false);
    }
  }

  ResolvedPlatformScript _powershell(
    PlatformScript script, {
    required bool preferPwsh,
    ScriptFallback? fallback,
  }) {
    final body = script.powershell?.trim() ?? '';
    if (body.isEmpty) {
      final cmdBody = script.cmd?.trim() ?? '';
      if (cmdBody.isNotEmpty) {
        return ResolvedPlatformScript(
          command: CliInstallerCommand('cmd', ['/C', cmdBody]),
          dialect: ScriptDialect.cmd,
          fallback: fallback,
        );
      }
      throw const PlatformScriptUnavailable(
        'This install step has no PowerShell or cmd script.',
      );
    }

    final resolved =
        (powerShellExecutable ?? HostInteractiveShell.resolvePowerShell)(
          preferPwsh: preferPwsh,
        );
    if (resolved == null) {
      throw const PlatformScriptUnavailable(
        'PowerShell was not found. Install PowerShell 7 and retry.',
      );
    }

    final usedDifferentPowerShell = resolved.isPwsh != preferPwsh;
    return ResolvedPlatformScript(
      command: CliInstallerCommand(resolved.path, [
        '-NoProfile',
        '-Command',
        body,
      ]),
      dialect: ScriptDialect.powershell,
      fallback:
          fallback ??
          (usedDifferentPowerShell
              ? (preferPwsh
                    ? ScriptFallback.pwshToPowerShell
                    : ScriptFallback.powershellToPwsh)
              : null),
    );
  }
}
