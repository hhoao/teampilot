import '../../../models/install_job/install_job_context.dart';
import '../../../models/install_job/install_job_key.dart';
import '../../../models/install_job/install_job_scope.dart';
import '../../../models/install_job/install_job_spec.dart';
import '../../cli/cli_installer_service.dart';
import '../../cli/agent_capability_catalog.dart';

import '../install_job_runner.dart';

typedef SshProfileById = SshProfile? Function(String profileId);

final class CliInstallJobRunner implements InstallJobRunner {
  CliInstallJobRunner({
    required AgentCapabilityCatalog registry,
    required CliInstallerService Function() installerFactory,
    SshProfileById? sshProfileById,
    required AcpAdapterInstaller? Function(String target) adapterResolver,
  }) : _registry = registry,
       _installerFactory = installerFactory,
       _sshProfileById = sshProfileById,
       _adapterResolver = adapterResolver;

  final AgentCapabilityCatalog _registry;
  final CliInstallerService Function() _installerFactory;
  final SshProfileById? _sshProfileById;
  final AcpAdapterInstaller? Function(String target) _adapterResolver;

  @override
  InstallJobKind get kind => InstallJobKind.cliExecutable;

  @override
  bool supports(InstallJobKey key) {
    if (key.kind != kind) return false;
    return _adapterFor(key.target) != null ||
        isRegisteredAgentId(_registry, key.target);
  }

  @override
  Future<T> run<T>(InstallJobSpec<T> spec, InstallJobContext ctx) async {
    final adapter = _adapterFor(spec.key.target);
    final cli = tryDecodeRegisteredAgentId(_registry, spec.key.target);
    if (adapter == null && cli == null) {
      throw StateError('Unknown CLI target: ${spec.key.target}');
    }

    final (mode, sshProfile) = _resolveInstallTarget(spec.key.scope);
    void onProgress(CliInstallProgress progress) =>
        _reportCliProgress(ctx, progress);
    final result = adapter != null
        ? await _installerFactory().installAdapter(
            installer: adapter,
            mode: mode,
            sshProfile: sshProfile,
            onProgress: onProgress,
            onOutputLine: ctx.appendLog,
            isCancelled: () => ctx.isCancelled,
            onProcessStarted: ctx.registerProcess,
          )
        : await _installerFactory().install(
            cli: cli!,
            mode: mode,
            sshProfile: sshProfile,
            onProgress: onProgress,
            onOutputLine: ctx.appendLog,
            isCancelled: () => ctx.isCancelled,
            onProcessStarted: ctx.registerProcess,
          );

    if (!result.success) {
      throw StateError(result.message);
    }
    return result as T;
  }

  AcpAdapterInstaller? _adapterFor(String target) =>
      _adapterResolver.call(target);

  (CliInstallMode, SshProfile?) _resolveInstallTarget(InstallJobScope scope) {
    return switch (scope) {
      InstallJobScopeLocal() => (CliInstallMode.local, null),
      InstallJobScopeSsh(:final profileId) => _resolveSsh(profileId),
    };
  }

  (CliInstallMode, SshProfile?) _resolveSsh(String profileId) {
    final profile = _sshProfileById?.call(profileId);
    if (profile == null) {
      throw StateError('SSH profile not found: $profileId');
    }
    return (CliInstallMode.ssh, profile);
  }
}

void _reportCliProgress(InstallJobContext ctx, CliInstallProgress progress) {
  final phaseLabel = _cliInstallPhaseLabel(progress.phase);
  final detail = progress.detail?.trim();
  if (isUserFacingCliInstallDetail(detail)) {
    ctx.reportPhase(phaseLabel, detail: detail);
    return;
  }
  ctx.reportPhase(phaseLabel);
}

String _cliInstallPhaseLabel(CliInstallPhase phase) => switch (phase) {
  CliInstallPhase.checkingNpm => 'Checking npm',
  CliInstallPhase.bootstrappingNode => 'Bootstrapping Node',
  CliInstallPhase.installingCli => 'Installing CLI',
  CliInstallPhase.locatingExecutable => 'Locating executable',
  CliInstallPhase.downloading => 'Downloading adapter',
  CliInstallPhase.extracting => 'Extracting adapter',
  CliInstallPhase.syncingRemoteWorkspace => 'Syncing remote workspace',
};
