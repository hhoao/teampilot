import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Official package is `@bytedance/doubao-cli`. The binary name `doubao` also
/// belongs to unrelated tools, so installs pin this package.
final class DoubaoExecutableCapability extends NpmInstallerCapability
    implements CliExecutableCapability {
  const DoubaoExecutableCapability();

  @override
  String get npmPackage => '@bytedance/doubao-cli';

  @override
  String get executableName => 'doubao';

  @override
  String get displayName => 'Doubao CLI';

  @override
  String get labelKey => 'doubao.displayName';

  @override
  String get defaultExecutableName => 'doubao';

  @override
  String get preferencesPathKey => 'doubao';

  @override
  Future<String?> locateRemote(SshCommandRunner run) =>
      const DefaultRemoteCliLocator('doubao').locate(run);

  @override
  CliExecutablePathRowSpec get executablePathRowSpec =>
      const CliExecutablePathRowSpec(
        titleKey: null,
        subtitleKey: null,
        fieldKey: 'doubao-cli-executable-path-field',
        browseKey: 'doubao-cli-executable-path-browse-button',
        resetKey: 'doubao-cli-executable-path-reset-button',
        debouncerTag: 'doubao_cli_executable_path',
        installKey: 'doubao-cli-install-button',
        showDividerBelow: true,
      );
}
