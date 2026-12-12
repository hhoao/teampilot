import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class FakeCliExecutable implements CliExecutableCapability {
  const FakeCliExecutable({
    this.labelKey = 'alpha',
    this.defaultExecutableName = 'alpha',
    this.supportsInstaller = true,
  });

  @override
  final String labelKey;

  @override
  final String defaultExecutableName;

  @override
  String get preferencesPathKey => 'path.$defaultExecutableName';

  @override
  Future<String?> locateRemote(SshCommandRunner run) async => null;

  @override
  final bool supportsInstaller;

  @override
  Future<CliInstallResult> install(CliInstallContext context) async =>
      const CliInstallResult(success: false, message: 'no installer');

  @override
  CliExecutablePathRowSpec get executablePathRowSpec =>
      const CliExecutablePathRowSpec(
        titleKey: null,
        subtitleKey: null,
        sshSubtitleKey: null,
        fieldKey: 'field',
        browseKey: 'browse',
        resetKey: 'reset',
        debouncerTag: 'debounce',
        installKey: 'install',
      );
}

final class FakeCliLatestVersion implements CliLatestVersionCapability {
  const FakeCliLatestVersion(this.latestVersionSource);

  @override
  final LatestVersionSource latestVersionSource;
}

/// Registers one fake CLI that is launchable, executable, and version-aware.
List<AgentCapability> fakeCliCapabilities({
  required String latest,
  String labelKey = 'alpha',
  String executableName = 'alpha',
}) => [
  FakeCliExecutable(labelKey: labelKey, defaultExecutableName: executableName),
  FakeCliLatestVersion(FixedLatestVersionSource(latest)),
];
