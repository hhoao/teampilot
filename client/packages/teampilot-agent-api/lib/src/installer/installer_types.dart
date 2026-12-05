import 'package:teampilot_agent_api/teampilot_agent_api.dart';

enum CliInstallMode { local, ssh }

enum CliInstallPhase {
  checkingNpm,
  bootstrappingNode,
  installingCli,
  locatingExecutable,

  /// Standalone adapter archive download (non-npm ACP adapters).
  downloading,

  /// Standalone adapter archive extraction (non-npm ACP adapters).
  extracting,

  /// Off-home workspace materialize / config after CLI is present.
  syncingRemoteWorkspace,
}

class CliInstallProgress {
  const CliInstallProgress({required this.phase, this.detail});

  final CliInstallPhase phase;
  final String? detail;
}

class CliInstallerCommand {
  const CliInstallerCommand(this.executable, this.arguments);

  final String executable;
  final List<String> arguments;

  /// Runs [scriptBody] under a non-interactive POSIX shell (`sh -c`).
  ///
  /// Use for remote SSH exec and local Unix inline scripts — the single entry
  /// for anything that needs env expansion (`$HOME`, …) or shell builtins.
  factory CliInstallerCommand.unixShellScript(String scriptBody) =>
      CliInstallerCommand('sh', ['-c', scriptBody]);

  /// `command -v <name>` — safe as a direct SSH exec argv (no shell needed).
  factory CliInstallerCommand.commandV(String executableName) =>
      CliInstallerCommand('command', ['-v', executableName]);

  /// `npm install -g <package>` using [npmCommand] as argv0.
  ///
  /// Wraps in [unixShellScript] when [npmCommand] needs shell expansion.
  /// Bootstrapped npm is a Node shebang script — Node must be on PATH.
  /// Uses one-shot `--prefix ~/.local` so the binary lands in `~/.local/bin`
  /// without writing `prefix` into the user's `~/.npmrc`. Used for Linux and
  /// SSH; macOS desktop installs with the user's npm use [TeampilotNodeInstall
  /// .existingNpmPackageInstall] instead.
  factory CliInstallerCommand.npmGlobalInstall({
    required String npmCommand,
    required String package,
  }) {
    if (needsUnixShellInvocation(npmCommand)) {
      final binDir = npmCommand.replaceAll(RegExp(r'/npm$'), '');
      return CliInstallerCommand.unixShellScript(
        'export PATH="$binDir:\$HOME/.local/bin:\$PATH"\n'
        'npm install -g --prefix "\$HOME/.local" $package',
      );
    }
    return CliInstallerCommand.unixShellScript(
      'export PATH="\$HOME/.local/bin:\$PATH"\n'
      '$npmCommand install -g --prefix "\$HOME/.local" $package',
    );
  }

  /// Whether [executable] must run under a shell on remote SSH exec.
  static bool needsUnixShellInvocation(String executable) =>
      executable.contains(r'$') || executable.contains(' ');

  /// Wire format for Process / SSH exec — always use this at the transport edge.
  String get commandLine =>
      [executable, ...arguments.map(_shellQuoteIfNeeded)].join(' ');

  static String _shellQuoteIfNeeded(String value) {
    if (value.isEmpty) return "''";
    if (!value.contains(RegExp(r'\s'))) return value;
    return "'${value.replaceAll("'", "'\"'\"'")}'";
  }
}

class CliInstallerCommandResult {
  const CliInstallerCommandResult({
    required this.exitCode,
    this.stdout = '',
    this.stderr = '',
  });

  final int exitCode;
  final String stdout;
  final String stderr;

  String get output {
    final text = [
      stdout.trim(),
      stderr.trim(),
    ].where((value) => value.isNotEmpty).join('\n');
    return text;
  }
}

class CliInstallResult {
  const CliInstallResult({
    required this.success,
    required this.message,
    this.executablePath,
  });

  final bool success;
  final String message;
  final String? executablePath;
}

typedef LocalCliInstallRunner =
    Future<CliInstallerCommandResult> Function(CliInstallerCommand command);
typedef SshCliInstallRunner =
    Future<CliInstallerCommandResult> Function(
      SshProfile profile,
      CliInstallerCommand command,
    );

typedef CliInstallProgressCallback = void Function(CliInstallProgress progress);

/// Internal provision stage tags — fine for logs, not for end-user UI.
bool isUserFacingCliInstallDetail(String? detail) {
  final trimmed = detail?.trim() ?? '';
  if (trimmed.isEmpty) return false;
  const internal = <String>{
    'connecting',
    'stage-session',
    'manifest-flush',
    'cursor-home-passthrough',
    'materialize',
    'workspace-config',
    'resolve-work-ctx',
    'ensure-cli',
  };
  return !internal.contains(trimmed);
}

String? firstInstallerOutputLine(CliInstallerCommandResult result) {
  if (result.exitCode != 0) return null;
  final line = result.stdout.split('\n').first.trim();
  return line.isEmpty ? null : line;
}

String installerFailureMessage(String title, CliInstallerCommandResult result) {
  final output = result.output;
  if (output.isEmpty) return '$title (exit ${result.exitCode}).';
  return '$title (exit ${result.exitCode}): $output';
}

/// Message for a finished local install whose binary could not be resolved.
///
/// Never advises a PATH edit: the install itself succeeded, so what failed is
/// our discovery of where the vendor put the file. [installDir] is that layout
/// when the CLI knows it, so the user has one concrete place to look.
String executableNotLocatedMessage(String displayName, {String? installDir}) {
  final lookFor = installDir == null ? '' : ' Look under $installDir.';
  return '$displayName installed, but its executable could not be located.'
      '$lookFor Set the executable path manually.';
}
