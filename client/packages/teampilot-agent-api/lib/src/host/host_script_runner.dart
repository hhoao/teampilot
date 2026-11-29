import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../installer/installer_types.dart';
import 'host_execution_environment.dart';

/// Builds hook command strings and installer argv for [HostExecutionEnvironment].
///
/// Launcher defaults preserve hook behavior. Local installers override
/// [posixInlineShell] / [posixFileShell] / [powerShellExecutable] when the user
/// picked Git Bash or PowerShell 7 as the default terminal.
final class HostScriptRunner implements HookScriptHost {
  const HostScriptRunner(
    this.environment, {
    this.posixInlineShell = 'sh',
    this.posixFileShell = 'bash',
    this.powerShellExecutable = 'powershell',
  });

  final HostExecutionEnvironment environment;
  final String posixInlineShell;
  final String posixFileShell;
  final String powerShellExecutable;

  @override
  HostScriptDialect get dialect => environment.dialect;

  @override
  String hookFileName(String baseName) => '$baseName${dialect.scriptExtension}';

  @override
  String escapePath(String path) => switch (dialect) {
    HostScriptDialect.bash => path.replaceAll('"', r'\"'),
    HostScriptDialect.powershell => path.replaceAll('"', '""'),
  };

  /// Claude `settings.json` PreToolUse `command` for [scriptPath].
  @override
  String commandStringForScriptFile(String scriptPath) {
    final escaped = escapePath(scriptPath);
    return switch (dialect) {
      HostScriptDialect.bash => '${_shellWord(posixFileShell)} "$escaped"',
      HostScriptDialect.powershell =>
        '${_shellWord(powerShellExecutable)} '
            '-NoProfile -ExecutionPolicy Bypass -File "$escaped"',
    };
  }

  CliInstallerCommand installerCommandForScriptFile(String scriptPath) {
    return switch (dialect) {
      HostScriptDialect.bash => CliInstallerCommand(posixFileShell, [
        scriptPath,
      ]),
      HostScriptDialect.powershell => CliInstallerCommand(
        powerShellExecutable,
        ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath],
      ),
    };
  }

  CliInstallerCommand installerCommandForInline(String scriptBody) {
    return switch (dialect) {
      HostScriptDialect.bash => CliInstallerCommand(posixInlineShell, [
        '-c',
        scriptBody,
      ]),
      HostScriptDialect.powershell => CliInstallerCommand(
        powerShellExecutable,
        ['-NoProfile', '-Command', scriptBody],
      ),
    };
  }

  static String _shellWord(String executable) {
    if (!executable.contains(RegExp(r'\s'))) return executable;
    return '"${executable.replaceAll('"', r'\"')}"';
  }
}
