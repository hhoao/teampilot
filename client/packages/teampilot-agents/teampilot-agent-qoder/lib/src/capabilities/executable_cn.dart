import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'dart:io' show Platform;

import '../qoder_cn_bin.dart';

/// Qoder CLI CN (`qoderclicn`) identity and installer.
///
/// The CN distribution uses the official `https://qoder.com.cn/install`
/// script (which redirects to `static.qoder.com.cn`). It is not published on
/// npm, so the global npm installer does not apply.
///
/// The script only bootstraps a binary and then hands over to
/// `qoderclicn install`, which places a *versioned* executable under
/// `<home>/.qoder-cn/bin/qoderclicn/` and (on Windows) `cmd` dispatcher shims
/// under `<home>/.qoder-cn/entry/`. Nothing is ever exposed as `qoderclicn`
/// on PATH, and the installer's PATH update can also fail (EPERM on
/// `reg.exe`), so PATH-based discovery is not sufficient on Windows.
final class QoderCnExecutableCapability
    implements
        CliExecutableCapability,
        CliLocalExecutableLocator,
        CliPreferredLaunchExecutable,
        CliLatestVersionCapability {
  const QoderCnExecutableCapability({
    QoderCnFileSystem fs = const QoderCnFileSystem.io(),
    Map<String, String>? environment,
  }) : _fs = fs,
       _environment = environment;

  static final _releaseManifest = Uri.parse(
    'https://static.qoder.com.cn/qoder-cli-cn/channels/manifest.json',
  );

  @override
  LatestVersionSource get latestVersionSource =>
      HttpLatestVersionSource(_releaseManifest, jsonField: 'latest');

  static const executableName = 'qoderclicn';
  static const displayName = 'Qoder CLI CN';
  static const installScript = 'curl -fsSL https://qoder.com.cn/install | bash';

  static const installPlatformScript = PlatformScript(
    posix: 'curl -fsSL https://qoder.com.cn/install | bash',
    powershell: 'irm https://qoder.com.cn/install.ps1 | iex',
    cmd:
        r'curl.exe -fsSL https://qoder.com.cn/install.cmd -o %TEMP%\qoder-install.cmd && call %TEMP%\qoder-install.cmd',
  );

  final QoderCnFileSystem _fs;
  final Map<String, String>? _environment;

  static String get _postInstallLocateScript => qoderCnPostInstallLocateScript(
    fallbackScript: NpmInstallerCapability.remotePostInstallLocateScript(
      executableName,
    ),
  );

  @override
  String get labelKey => 'qoder.displayNameCn';

  @override
  String get defaultExecutableName => executableName;

  @override
  String get preferencesPathKey => 'qoder-cn';

  @override
  Future<String?> locateRemote(SshCommandRunner run) =>
      const DefaultRemoteCliLocator(
        executableName,
        extraWellKnownProbes: [qoderCnRemoteBinProbe],
      ).locate(run);

  @override
  Future<String?> locateLocal({
    required CliProcessRunner runner,
    bool includeShellFallback = true,
  }) async {
    final wellKnown = _installedExecutable(isWindows: Platform.isWindows);
    if (wellKnown != null) {
      if (Platform.isWindows) return wellKnown;
      final probe = await _probeExecutable(runner, wellKnown);
      if (probe != null) return probe;
    }
    return CliToolLocator(
      executableName,
    ).locate(runner: runner, includeShellFallback: includeShellFallback);
  }

  @override
  String? preferLaunchExecutable({
    required String userPath,
    required String? discoveredPath,
  }) {
    final user = userPath.trim();
    // The CN installer writes version-suffixed binaries, so a stored absolute
    // path goes stale on upgrade; only honour it while it still exists.
    if (user.isNotEmpty && (!_looksLikePath(user) || _fs.fileExists(user))) {
      return user;
    }
    final discovered = discoveredPath?.trim() ?? '';
    if (discovered.isNotEmpty) return discovered;
    final installed = _installedExecutable(isWindows: Platform.isWindows);
    if (installed != null) return installed;
    return user.isEmpty ? null : user;
  }

  @override
  CliExecutablePathRowSpec get executablePathRowSpec =>
      const CliExecutablePathRowSpec(
        titleKey: null,
        subtitleKey: null,
        fieldKey: 'qoder-cn-cli-executable-path-field',
        browseKey: 'qoder-cn-cli-executable-path-browse-button',
        resetKey: 'qoder-cn-cli-executable-path-reset-button',
        debouncerTag: 'qoder_cn_cli_executable_path',
        installKey: 'qoder-cn-cli-install-button',
        showDividerBelow: true,
      );

  @override
  bool get supportsInstaller => true;

  @override
  Future<CliInstallResult> install(CliInstallContext context) {
    return switch (context.mode) {
      CliInstallMode.local => _installLocal(context),
      CliInstallMode.ssh => _installSsh(context),
    };
  }

  Future<CliInstallResult> _installLocal(CliInstallContext context) async {
    final host = context.host;
    final install = await host.runLocalScript(
      installPlatformScript,
      phase: CliInstallPhase.installingCli,
      streamOutput: true,
    );
    if (install.exitCode != 0) {
      return CliInstallResult(
        success: false,
        message: installerFailureMessage(
          '$displayName install failed',
          install,
        ),
      );
    }
    if (host.isCancelled) return _cancelled();
    host.report(CliInstallPhase.locatingExecutable);
    // The host resolves through this CLI's own CliLocalExecutableLocator, which
    // reads the `.qoder-cn` layout before falling back to PATH.
    final path = await host.locateExecutable(executableName);
    if (path == null) {
      return CliInstallResult(
        success: false,
        message: executableNotLocatedMessage(
          displayName,
          installDir: _installDirHint(isWindows: host.isWindows),
        ),
      );
    }
    return CliInstallResult(
      success: true,
      message: '$displayName installed.',
      executablePath: path,
    );
  }

  Future<CliInstallResult> _installSsh(CliInstallContext context) async {
    final profile = context.sshProfile;
    if (profile == null) {
      return const CliInstallResult(
        success: false,
        message:
            'Select an SSH server before installing Qoder CLI CN remotely.',
      );
    }
    final host = context.host;
    host.report(CliInstallPhase.installingCli, detail: displayName);
    final install = await host.runSsh(
      profile,
      CliInstallerCommand.unixShellScript(installScript),
    );
    if (install.exitCode != 0) {
      return CliInstallResult(
        success: false,
        message: installerFailureMessage(
          'Remote $displayName install failed',
          install,
        ),
      );
    }
    if (host.isCancelled) return _cancelled();
    host.report(CliInstallPhase.locatingExecutable);
    final resolved = await host.runSsh(
      profile,
      CliInstallerCommand.unixShellScript(_postInstallLocateScript),
    );
    final path = firstInstallerOutputLine(resolved);
    if (path == null) {
      return CliInstallResult(
        success: false,
        message:
            '$displayName install finished but $executableName could not be '
            'located on ${profile.hostIdentifier}.',
      );
    }
    return CliInstallResult(
      success: true,
      message: '$displayName installed on ${profile.hostIdentifier}.',
      executablePath: path,
    );
  }

  String? _installedExecutable({required bool isWindows}) =>
      qoderCnInstalledExecutable(
        homeDirectory: qoderCnHomeDirectory(
          isWindows: isWindows,
          environment: _environment,
        ),
        isWindows: isWindows,
        fs: _fs,
      );

  /// The layout `qoderclicn install` writes, phrased for a failure message.
  String? _installDirHint({required bool isWindows}) {
    final root = qoderCnInstallRoot(
      homeDirectory: qoderCnHomeDirectory(
        isWindows: isWindows,
        environment: _environment,
      ),
      isWindows: isWindows,
    );
    if (root == null) return null;
    return isWindows
        ? '$root\\bin\\qoderclicn\\$executableName-<version>.exe'
        : '$root/bin/qoderclicn';
  }

  static Future<String?> _probeExecutable(
    CliProcessRunner runner,
    String path,
  ) async {
    try {
      final quoted = path.replaceAll("'", r"'\''");
      final result = await runner('sh', [
        '-c',
        "test -x '$quoted' && printf '%s\\n' '$quoted'",
      ]);
      if (result.exitCode != 0) return null;
      return CliToolLocator.parseFirstStdoutLine(result.stdout);
    } on Object {
      return null;
    }
  }

  static CliInstallResult _cancelled() =>
      const CliInstallResult(success: false, message: 'Cancelled');

  static bool _looksLikePath(String executable) =>
      executable.contains('/') ||
      executable.contains(r'\') ||
      executable.contains(':');
}
