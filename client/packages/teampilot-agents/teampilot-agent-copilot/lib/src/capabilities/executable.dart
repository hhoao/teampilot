import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// GitHub Copilot CLI identity and the official npm installer (`@github/copilot`).
final class CopilotExecutableCapability extends NpmInstallerCapability
    implements CliExecutableCapability {
  const CopilotExecutableCapability();

  static const packageName = '@github/copilot';

  @override
  String get npmPackage => packageName;

  @override
  String get executableName => 'copilot';

  @override
  String get displayName => 'GitHub Copilot';

  @override
  String get labelKey => 'copilot.displayName';

  @override
  String get defaultExecutableName => 'copilot';

  @override
  String get preferencesPathKey => 'copilot';

  @override
  Future<String?> locateRemote(SshCommandRunner run) =>
      const DefaultRemoteCliLocator('copilot').locate(run);

  @override
  CliExecutablePathRowSpec get executablePathRowSpec =>
      const CliExecutablePathRowSpec(
        titleKey: null,
        subtitleKey: null,
        fieldKey: 'copilot-cli-executable-path-field',
        browseKey: 'copilot-cli-executable-path-browse-button',
        resetKey: 'copilot-cli-executable-path-reset-button',
        debouncerTag: 'copilot_cli_executable_path',
        installKey: 'copilot-cli-install-button',
        showDividerBelow: true,
      );
}
