import 'dart:convert';
import 'dart:io';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../doubao_acp_script.dart';

/// Installs the embedded `doubao-acp` script. Tests pass [binDirectory] so a
/// local install does not write the user's real `~/.local/bin`.
final class DoubaoAcpAdapterInstaller implements AcpAdapterInstaller {
  const DoubaoAcpAdapterInstaller({this.binDirectory});

  static const jobTarget = 'adapter:doubao-acp';
  static const executable = 'doubao-acp';

  final String? binDirectory;

  @override
  String get adapterJobTarget => jobTarget;

  @override
  String get executableName => executable;

  @override
  String get displayName => 'Doubao ACP adapter';

  @override
  bool get supportsInstaller => true;

  @override
  LatestVersionSource get latestVersionSource =>
      const FixedLatestVersionSource('1');

  @override
  Future<String?> installedVersion() async => '1';

  @override
  Future<String?> resolveInstalledPath() async {
    final dir = binDirectory ?? _homeBinDir();
    if (dir == null) return null;
    final path = _join(dir, executable);
    return File(path).existsSync() ? path : null;
  }

  @override
  Future<CliInstallResult> install(CliInstallContext context) async {
    if (context.mode == CliInstallMode.ssh) return _installSsh(context);
    final dir = binDirectory ?? _homeBinDir();
    if (dir == null) {
      return const CliInstallResult(
        success: false,
        message: 'HOME is not set, so the Doubao ACP adapter has nowhere to go.',
      );
    }
    final path = _join(dir, executable);
    await Directory(dir).create(recursive: true);
    await File(path).writeAsString(doubaoAcpScript);
    if (!Platform.isWindows) {
      final chmod = await Process.run('chmod', ['+x', path]);
      if (chmod.exitCode != 0) {
        return CliInstallResult(
          success: false,
          message: 'chmod +x failed for $path',
          executablePath: path,
        );
      }
    }
    return CliInstallResult(
      success: true,
      message: 'Doubao ACP adapter installed.',
      executablePath: path,
    );
  }

  Future<CliInstallResult> _installSsh(CliInstallContext context) async {
    final profile = context.sshProfile;
    if (profile == null) {
      return const CliInstallResult(
        success: false,
        message: 'Select an SSH server before installing the Doubao adapter.',
      );
    }
    context.host.report(CliInstallPhase.installingCli);
    final installed = await context.host.runSsh(
      profile,
      CliInstallerCommand.unixShellScript(doubaoAcpRemoteInstallScript()),
    );
    if (installed.exitCode != 0) {
      return CliInstallResult(
        success: false,
        message: installerFailureMessage(
          'Remote Doubao adapter install failed',
          installed,
        ),
      );
    }
    final lines = installed.stdout
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    final path = lines.isEmpty ? null : lines.last;
    return CliInstallResult(
      success: path != null,
      message: path == null
          ? 'Remote Doubao adapter install did not report a path.'
          : 'Doubao ACP adapter installed.',
      executablePath: path,
    );
  }
}

/// Remote `sh -c` body. The script is base64 so its quotes survive the shell.
String doubaoAcpRemoteInstallScript() {
  final encoded = base64Encode(utf8.encode(doubaoAcpScript));
  return 'set -eu\n'
      'python3 -c "import base64,pathlib; '
      'p=pathlib.Path.home().joinpath(\'.local\',\'bin\',\'doubao-acp\'); '
      'p.parent.mkdir(parents=True, exist_ok=True); '
      'p.write_bytes(base64.b64decode(\\"$encoded\\")); '
      'p.chmod(0o755); print(p)"\n';
}

String? _homeBinDir() {
  final home = Platform.environment['HOME']?.trim() ?? '';
  if (home.isEmpty) return null;
  return _join(home, '.local/bin');
}

String _join(String dir, String name) {
  if (dir.endsWith('/') || dir.endsWith(r'\')) return '$dir$name';
  return '$dir${Platform.pathSeparator}$name';
}
