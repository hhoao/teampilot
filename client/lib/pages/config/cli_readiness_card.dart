import 'package:teampilot_common/agent_id.dart';
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/session_preferences_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/cli_binary_kind.dart';
import '../../models/install_job/install_cancel_policy.dart';
import '../../models/install_job/install_job_key.dart';
import '../../models/install_job/install_job_spec.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../services/app/connection_mode_service.dart';
import '../../services/cli/acp_adapter_discovery.dart';
import '../../services/cli/cli_executable_discovery.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../../services/install/install_job_enqueue.dart';
import '../../services/install/install_job_keys.dart';
import '../../services/install/install_job_registry.dart';
import '../../services/install/install_job_scope_resolver.dart';
import '../../services/remote/remote_cli_readiness.dart';
import '../../services/remote/remote_profile_context.dart';
import '../../utils/ui/app_keys.dart';
import '../../widgets/app_toast/app_toast.dart';
import '../../widgets/cli/cli_brand_icon.dart';
import 'cli_readiness_path_row.dart';

enum CliReadinessChipKind { ready, updateAvailable, needsSetup }

CliReadinessChipKind readinessChip({
  required bool cliKnown,
  required bool needsAdapter,
  required bool adapterKnown,
  required bool cliUpdate,
  required bool adapterUpdate,
}) {
  if (!cliKnown || (needsAdapter && !adapterKnown)) {
    return CliReadinessChipKind.needsSetup;
  }
  if (cliUpdate || adapterUpdate) return CliReadinessChipKind.updateAvailable;
  return CliReadinessChipKind.ready;
}

bool isVersionUpdateAvailable({
  required String? installed,
  required String? latest,
}) {
  if (installed == null || latest == null) return false;
  final installedToken = cliVersionToken(installed) ?? installed.trim();
  final latestToken = cliVersionToken(latest) ?? latest.trim();
  return installedToken != latestToken;
}

String displayCliVersion(String? installed, String unknown) {
  if (installed == null || installed.trim().isEmpty) return unknown;
  return cliVersionToken(installed) ?? installed;
}

class CliReadinessCard extends StatefulWidget {
  const CliReadinessCard({
    required this.cli,
    required this.cubit,
    this.versionProbe,
    this.locateOverride,
    super.key,
  });

  final AgentId cli;
  final SessionPreferencesCubit cubit;
  final CliVersionProbe? versionProbe;

  /// Test seam to avoid spawning discovery subprocesses.
  final Future<String?> Function()? locateOverride;

  @override
  State<CliReadinessCard> createState() => _CliReadinessCardState();
}

class _CliReadinessCardState extends State<CliReadinessCard> {
  late final CliVersionProbe _probe;
  bool _locatingCli = false;
  bool _locatingAdapter = false;
  bool? _remoteAdapterKnown;
  String _remoteAdapterPath = '';
  bool _installingRemoteAdapter = false;
  bool? _remoteCliKnown;
  String _remoteCliPath = '';
  String? _remoteCliVersion;
  String? _remoteAdapterVersion;

  AgentCapabilityCatalog get _registry => AgentCatalogScope.of(context);

  CliExecutableCapability? get _executable =>
      _registry.capability<CliExecutableCapability>(widget.cli);

  AcpSettingsCapability? get _settings =>
      _registry.capability<AcpSettingsCapability>(widget.cli);

  bool get _separateAdapter => _settings?.usesSeparateAdapter == true;

  bool get _canChooseTransport => _registry.canChooseProtocol(widget.cli);

  String? _remoteTargetId;
  bool _localRefreshStarted = false;

  @override
  void initState() {
    super.initState();
    _probe = widget.versionProbe ?? CliVersionProbe();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final mode = context.read<ConnectionModeService>();
    if (!mode.isRemoteWorkPlane) {
      if (_localRefreshStarted) return;
      _localRefreshStarted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_refreshLatest());
      });
      return;
    }
    final profile = remoteSshProfileFromContext(context);
    if (profile == null) return;
    final targetId = mode.isTermuxMode
        ? RuntimeTarget.termuxDefaultId
        : 'ssh:${profile.id}';
    if (targetId == _remoteTargetId) return;
    _remoteTargetId = targetId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_refreshLatest());
      unawaited(_refreshRemoteCli());
      if (_separateAdapter) unawaited(_refreshRemoteAdapter());
    });
  }

  Future<void> _refreshLatest() async {
    final cliSource = _registry
        .capability<CliLatestVersionCapability>(widget.cli)
        ?.latestVersionSource;
    if (cliSource != null) {
      final latest = await cliSource.latestVersion(_probe);
      if (!mounted) return;
      if (latest != null) {
        widget.cubit.mergeBinaryVersion(
          cli: widget.cli,
          kind: CliBinaryKind.cli,
          latest: latest,
        );
      }
    }
    final adapterSource = _settings?.adapterInstaller?.latestVersionSource;
    if (adapterSource != null) {
      final latest = await adapterSource.latestVersion(_probe);
      if (!mounted) return;
      if (latest != null) {
        widget.cubit.mergeBinaryVersion(
          cli: widget.cli,
          kind: CliBinaryKind.adapter,
          latest: latest,
        );
      }
    }
  }

  Future<void> _probeInstalled(CliBinaryKind kind, String path) async {
    if (!_looksAbsolute(path)) return;
    final version = await _probe.installed(path);
    if (!mounted || version == null) return;
    widget.cubit.mergeBinaryVersion(
      cli: widget.cli,
      kind: kind,
      installed: version,
    );
  }

  /// Prefers the installer's own version (registry-pinned binary layouts)
  /// and falls back to probing `<binary> --version`.
  Future<void> _probeAdapterVersion(String path) async {
    if (!mounted) return;
    final adapter = _settings?.adapterInstaller;
    final reported = await adapter?.installedVersion();
    if (!mounted) return;
    if (reported != null && reported.isNotEmpty) {
      widget.cubit.mergeBinaryVersion(
        cli: widget.cli,
        kind: CliBinaryKind.adapter,
        installed: reported,
      );
      return;
    }
    await _probeInstalled(CliBinaryKind.adapter, path);
  }

  static bool _looksAbsolute(String value) =>
      value.contains('/') || value.contains(r'\');

  /// Remote work plane target + readiness service, or null when not remote.
  ({RuntimeTarget target, RemoteCliReadinessService readiness})?
  _remoteScope() {
    final mode = context.read<ConnectionModeService>();
    if (!mode.isRemoteWorkPlane) return null;
    final profile = remoteSshProfileFromContext(context);
    if (profile == null) return null;
    final readiness = context.read<RemoteCliReadinessService>();
    return (
      target: mode.isTermuxMode
          ? RuntimeTarget.termux()
          : RuntimeTarget.ssh(profile.id, label: profile.name),
      readiness: readiness,
    );
  }

  Future<void> _refreshRemoteCli() async {
    final scope = _remoteScope();
    if (scope == null) return;
    final result = await scope.readiness.probe(
      target: scope.target,
      cli: widget.cli,
      includeVersion: true,
    );
    if (!mounted) return;
    setState(() {
      _remoteCliKnown = result is RemoteCliReady;
      if (result is RemoteCliReady) {
        _remoteCliPath = result.path;
        _remoteCliVersion = result.version;
      } else {
        _remoteCliVersion = null;
      }
    });
  }

  Future<void> _refreshRemoteAdapter() async {
    if (!_separateAdapter) return;
    final scope = _remoteScope();
    if (scope == null) return;
    final result = await scope.readiness.probe(
      target: scope.target,
      cli: widget.cli,
      kind: CliBinaryKind.adapter,
      includeVersion: true,
    );
    final stored =
        (await scope.readiness.acpAdapterPathOverride(
          scope.target.id,
          widget.cli.value,
        ))?.trim() ??
        '';
    if (!mounted) return;
    setState(() {
      _remoteAdapterKnown = result is RemoteCliReady;
      _remoteAdapterPath = result is RemoteCliReady
          ? result.path
          : (stored.isNotEmpty ? stored : '');
      _remoteAdapterVersion = result is RemoteCliReady ? result.version : null;
    });
  }

  InstallJobKey _cliJobKey(BuildContext context) {
    return InstallJobKeys.cli(
      widget.cli.value,
      scope: installJobScopeForContext(context),
    );
  }

  InstallJobKey _adapterJobKey(BuildContext context) {
    return InstallJobKeys.acpAdapter(
      _settings?.adapterInstaller?.adapterJobTarget ?? 'adapter:unknown',
      scope: installJobScopeForContext(context),
    );
  }

  Future<void> _pickFile() async {
    final picked = (await FilePicker.pickFile(type: FileType.any))?.path;
    if (picked == null || !mounted) return;
    await widget.cubit.setCliExecutablePathFor(widget.cli, picked);
    await _probeInstalled(CliBinaryKind.cli, picked);
  }

  Future<void> _pickAdapterFile() async {
    final picked = (await FilePicker.pickFile(type: FileType.any))?.path;
    if (picked == null || !mounted) return;
    await widget.cubit.setAcpAdapterPathFor(widget.cli, picked);
    await _probeAdapterVersion(picked);
  }

  Future<void> _resetCliPath() async {
    final scope = _remoteScope();
    if (scope != null) {
      await scope.readiness.setCliPathOverride(
        scope.target.id,
        widget.cli.value,
        '',
      );
      if (!mounted) return;
      setState(() {
        _remoteCliPath = '';
        _remoteCliKnown = false;
        _remoteCliVersion = null;
      });
      return;
    }
    await widget.cubit.setCliExecutablePathFor(widget.cli, '');
  }

  Future<void> _resetAdapterPath() async {
    final scope = _remoteScope();
    if (scope != null) {
      await scope.readiness.setAcpAdapterPathOverride(
        scope.target.id,
        widget.cli.value,
        '',
      );
      if (!mounted) return;
      setState(() {
        _remoteAdapterPath = '';
        _remoteAdapterKnown = null;
        _remoteAdapterVersion = null;
      });
      return;
    }
    await widget.cubit.setAcpAdapterPathFor(widget.cli, '');
  }

  Future<void> _locateCli() async {
    final jobs = context.read<InstallJobRegistry>();
    if (_locatingCli || jobs.isRunning(_cliJobKey(context))) return;
    setState(() => _locatingCli = true);
    final title = _executable == null
        ? widget.cli.value
        : context.l10n.appProviderToolLabel(_executable!.labelKey);
    try {
      final scope = _remoteScope();
      if (scope != null) {
        final result = await scope.readiness.locate(
          target: scope.target,
          cli: widget.cli,
          includeVersion: true,
        );
        if (!mounted) return;
        final ready = result is RemoteCliReady;
        setState(() {
          _remoteCliKnown = ready;
          if (ready) {
            _remoteCliPath = result.path;
            _remoteCliVersion = result.version;
          } else {
            _remoteCliVersion = null;
          }
        });
        AppToast.show(
          context,
          message: ready
              ? context.l10n.cli.executablePathLocateSuccess(
                  name: title,
                  path: result.path,
                )
              : context.l10n.cli.executablePathLocateFailed(name: title),
          variant: ready ? TpToastVariant.success : TpToastVariant.error,
        );
        return;
      }
      final path = (await _resolveCliLocatePath())?.trim() ?? '';
      if (!mounted) return;
      if (path.isEmpty) {
        AppToast.show(
          context,
          message: context.l10n.cli.executablePathLocateFailed(name: title),
          variant: TpToastVariant.error,
        );
        return;
      }
      await widget.cubit.setCliExecutablePathFor(widget.cli, path);
      if (_looksAbsolute(path)) {
        widget.cubit.mergeLocatedExecutables({widget.cli: path});
      }
      await _probeInstalled(CliBinaryKind.cli, path);
      if (!mounted) return;
      AppToast.show(
        context,
        message: context.l10n.cli.executablePathLocateSuccess(
          name: title,
          path: path,
        ),
        variant: TpToastVariant.success,
      );
    } catch (_) {
      if (!mounted) return;
      AppToast.show(
        context,
        message: context.l10n.cli.executablePathLocateFailed(name: title),
        variant: TpToastVariant.error,
      );
    } finally {
      if (mounted) setState(() => _locatingCli = false);
    }
  }

  Future<String?> _resolveCliLocatePath() async {
    if (widget.locateOverride != null) return widget.locateOverride!();
    return CliExecutableDiscovery(registry: _registry).locateLocalCli(widget.cli);
  }

  Future<void> _installOrUpgradeCli({required bool upgrading}) async {
    final jobs = context.read<InstallJobRegistry>();
    final scope = installJobScopeForContext(context);
    final title = upgrading
        ? context.l10n.cli.installUpgrading
        : context.l10n.cli.installInstalling;
    setState(() {});
    final isRemote = context.read<ConnectionModeService>().isRemoteWorkPlane;
    try {
      final result = await jobs.installCli(
        cli: widget.cli,
        scope: scope,
        title: title,
        onSucceeded: (installResult) async {
          final path = installResult.executablePath?.trim() ?? '';
          if (path.isEmpty) return;
          if (isRemote) {
            await _refreshRemoteCli();
            return;
          }
          if (_looksAbsolute(path)) {
            widget.cubit.mergeLocatedExecutables({widget.cli: path});
          }
          await widget.cubit.setCliExecutablePathFor(widget.cli, path);
          await _probeInstalled(CliBinaryKind.cli, path);
        },
      );
      if (!mounted) return;
      AppToast.show(
        context,
        message: result.message,
        variant: result.success ? TpToastVariant.success : TpToastVariant.error,
      );
    } catch (error) {
      if (!mounted) return;
      AppToast.show(
        context,
        message: error.toString(),
        variant: TpToastVariant.error,
      );
    } finally {
      if (mounted) setState(() {});
    }
  }

  Future<void> _locateAdapter() async {
    if (_locatingAdapter) return;
    setState(() => _locatingAdapter = true);
    try {
      final scope = _remoteScope();
      if (scope != null) {
        final result = await scope.readiness.locate(
          target: scope.target,
          cli: widget.cli,
          kind: CliBinaryKind.adapter,
          includeVersion: true,
        );
        if (!mounted) return;
        final ready = result is RemoteCliReady;
        setState(() {
          _remoteAdapterKnown = ready;
          if (ready) {
            _remoteAdapterPath = result.path;
            _remoteAdapterVersion = result.version;
          }
        });
        AppToast.show(
          context,
          message: ready
              ? context.l10n.cli.executablePathLocateSuccess(
                  name: widget.cli.value,
                  path: result.path,
                )
              : context.l10n.cli.readinessAdapterMissing,
          variant: ready ? TpToastVariant.success : TpToastVariant.error,
        );
        return;
      }
      final found = await AcpAdapterDiscovery(
        registry: _registry,
      ).locateLocal();
      final path = found[widget.cli]?.trim() ?? '';
      if (!mounted) return;
      if (!_looksAbsolute(path)) {
        AppToast.show(
          context,
          message: context.l10n.cli.readinessAdapterMissing,
          variant: TpToastVariant.error,
        );
        return;
      }
      widget.cubit.mergeLocatedAcpAdapters({widget.cli: path});
      await widget.cubit.setAcpAdapterPathFor(widget.cli, path);
      await _probeAdapterVersion(path);
    } finally {
      if (mounted) setState(() => _locatingAdapter = false);
    }
  }

  Future<void> _installOrUpgradeAdapter({required bool upgrading}) async {
    final jobs = context.read<InstallJobRegistry>();
    final scope = _remoteScope();
    if (scope != null) {
      if (_installingRemoteAdapter) return;
      setState(() => _installingRemoteAdapter = true);
      try {
        final result = await jobs.enqueue(
          InstallJobSpec<RemoteCliReadiness>(
            key: _adapterJobKey(context),
            title: _adapterJobTitle(context.l10n),
            cancelPolicy: InstallCancelPolicy.cooperative,
            run: (ctx) async {
              final readiness = await scope.readiness.install(
                target: scope.target,
                cli: widget.cli,
                kind: CliBinaryKind.adapter,
              );
              if (readiness is RemoteCliFailed) {
                throw StateError(readiness.message);
              }
              return readiness;
            },
          ),
        );
        if (!mounted) return;
        await _refreshRemoteAdapter();
        if (!mounted) return;
        AppToast.show(
          context,
          message: result is RemoteCliReady
              ? context.l10n.cli.readinessReady
              : context.l10n.cli.readinessAdapterMissing,
          variant: result is RemoteCliReady
              ? TpToastVariant.success
              : TpToastVariant.error,
        );
      } finally {
        if (mounted) setState(() => _installingRemoteAdapter = false);
      }
      return;
    }
    final title = upgrading
        ? context.l10n.cli.installUpgrading
        : context.l10n.cli.installInstalling;
    setState(() {});
    try {
      final installer = _settings?.adapterInstaller;
      Future<void> onSucceeded(CliInstallResult installResult) async {
        final path = installResult.executablePath?.trim() ?? '';
        if (path.isEmpty || !_looksAbsolute(path)) return;
        widget.cubit.mergeLocatedAcpAdapters({widget.cli: path});
        await widget.cubit.setAcpAdapterPathFor(widget.cli, path);
        await _probeAdapterVersion(path);
      }

      final result = installer == null
          ? const CliInstallResult(
              success: false,
              message: 'No adapter installer',
            )
          : await jobs.installAcpAdapter(
              installer: installer,
              title: title,
              onSucceeded: onSucceeded,
            );
      if (!mounted) return;
      AppToast.show(
        context,
        message: result.message,
        variant: result.success ? TpToastVariant.success : TpToastVariant.error,
      );
    } catch (error) {
      if (!mounted) return;
      AppToast.show(
        context,
        message: error.toString(),
        variant: TpToastVariant.error,
      );
    } finally {
      if (mounted) setState(() {});
    }
  }

  /// Descriptive title for the remote adapter install job (the visible button
  /// label itself is the generic "install"; the row label carries the noun).
  String _adapterJobTitle(AppLocalizations l10n) =>
      l10n.remote.cliMachineReadinessAdapterLabel(
        cli: _executable == null
            ? widget.cli.value
            : l10n.appProviderToolLabel(_executable!.labelKey),
      );

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SessionPreferencesCubit, SessionPreferencesState>(
      bloc: widget.cubit,
      builder: (context, _) => _buildCard(context),
    );
  }

  Widget _buildCard(BuildContext context) {
    final l10n = context.l10n;
    final styles = TpTextStyles.of(context);
    final exec = _executable;
    if (exec == null) return const SizedBox.shrink();

    final spec = exec.executablePathRowSpec;
    final cubit = widget.cubit;
    final isRemote = context.select<ConnectionModeService, bool>(
      (service) => service.isRemoteWorkPlane,
    );
    final cliKnown = isRemote
        ? (_remoteCliKnown ?? cubit.hasKnownCliExecutable(widget.cli))
        : cubit.hasKnownCliExecutable(widget.cli);
    final adapterKnown = isRemote
        ? (_remoteAdapterKnown ?? _looksAbsolute(_remoteAdapterPath))
        : cubit.hasKnownAcpAdapter(widget.cli);
    final installedCliVersion = isRemote
        ? _remoteCliVersion
        : cubit.installedVersion(widget.cli, CliBinaryKind.cli);
    final installedAdapterVersion = isRemote
        ? _remoteAdapterVersion
        : cubit.installedVersion(widget.cli, CliBinaryKind.adapter);
    final cliUpdate = isVersionUpdateAvailable(
      installed: installedCliVersion,
      latest: cubit.latestVersion(widget.cli, CliBinaryKind.cli),
    );
    final adapterUpdate =
        _separateAdapter &&
        isVersionUpdateAvailable(
          installed: installedAdapterVersion,
          latest: cubit.latestVersion(widget.cli, CliBinaryKind.adapter),
        );
    final kind = readinessChip(
      cliKnown: cliKnown,
      needsAdapter: _separateAdapter,
      adapterKnown: adapterKnown,
      cliUpdate: cliUpdate,
      adapterUpdate: adapterUpdate,
    );
    final chipLabel = switch (kind) {
      CliReadinessChipKind.ready => l10n.cli.readinessReady,
      CliReadinessChipKind.updateAvailable => l10n.cli.readinessUpdateAvailable,
      CliReadinessChipKind.needsSetup => l10n.cli.readinessNeedsSetup,
    };
    final userPath = isRemote
        ? _remoteCliPath
        : cubit.configuredExecutablePath(widget.cli).trim();
    final cliVersion = displayCliVersion(
      installedCliVersion,
      l10n.cli.readinessVersionUnknown,
    );
    final jobs = context.read<InstallJobRegistry>();
    final installingCli = jobs.isRunning(_cliJobKey(context));
    final installingAdapter =
        _installingRemoteAdapter || jobs.isRunning(_adapterJobKey(context));
    final busyCli = _locatingCli || installingCli;
    final showCliInstall = !cliKnown && exec.supportsInstaller;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CliBrandIcon(
                cli: widget.cli,
                label: l10n.appProviderToolLabel(exec.labelKey),
                size: 28,
                borderRadius: 7,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  l10n.appProviderToolLabel(exec.labelKey),
                  style: styles.mdSemibold,
                ),
              ),
              TpStatusBadge(
                label: chipLabel,
                tone: kind == CliReadinessChipKind.ready
                    ? TpStatusBadgeTone.success
                    : TpStatusBadgeTone.warning,
              ),
              if (_canChooseTransport) ...[
                const SizedBox(width: 10),
                KeyedSubtree(
                  key: AppKeys.personalAcpSwitchFor(widget.cli),
                  child: _CliTransportPill(
                    acp: cubit.acpDefaultFor(widget.cli),
                    onChanged: (value) =>
                        cubit.setAcpDefaultFor(widget.cli, value),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          CliReadinessPathRow(
            label: l10n.cli.readinessRowCli,
            fieldKey: Key(spec.fieldKey),
            storedPath: userPath,
            discoveredPath: isRemote
                ? ''
                : cubit.discoveredExecutablePath(widget.cli),
            version: cliVersion,
            onPersist: (value) async {
              final scope = _remoteScope();
              if (scope != null) {
                await scope.readiness.setCliPathOverride(
                  scope.target.id,
                  widget.cli.value,
                  value,
                );
                if (!mounted) return;
                setState(() {
                  _remoteCliPath = value.trim();
                  _remoteCliKnown = _looksAbsolute(_remoteCliPath);
                });
                return;
              }
              await cubit.setCliExecutablePathFor(widget.cli, value);
            },
            browseKey: Key(spec.browseKey),
            onBrowse: (isRemote || busyCli) ? null : _pickFile,
            locateOrResetKey: Key(spec.resetKey),
            locateLabel: l10n.cli.executablePathLocate,
            resetLabel: l10n.cli.executablePathReset,
            onLocateOrReset: busyCli
                ? null
                : (userPath.isEmpty ? _locateCli : _resetCliPath),
            installKey: showCliInstall ? Key(spec.installKey) : null,
            onInstall: showCliInstall
                ? () => _installOrUpgradeCli(upgrading: false)
                : null,
            installing: installingCli,
            upgradeKey: cliUpdate
                ? AppKeys.cliUpgradeButtonFor(widget.cli)
                : null,
            onUpgrade: cliUpdate
                ? () => _installOrUpgradeCli(upgrading: true)
                : null,
            locating: _locatingCli,
          ),
          if (_separateAdapter) ...[
            const SizedBox(height: 12),
            _buildAcpAdapterRow(
              context,
              l10n: l10n,
              adapterKnown: adapterKnown,
              adapterUpdate: adapterUpdate,
              installingAdapter: installingAdapter,
              isRemote: isRemote,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAcpAdapterRow(
    BuildContext context, {
    required AppLocalizations l10n,
    required bool adapterKnown,
    required bool adapterUpdate,
    required bool installingAdapter,
    required bool isRemote,
  }) {
    final cubit = widget.cubit;
    final scope = _remoteScope();
    final remote = scope != null;
    final adapterStored = remote
        ? _remoteAdapterPath
        : cubit.configuredAcpAdapterPath(widget.cli);
    final adapterVersion = displayCliVersion(
      remote
          ? _remoteAdapterVersion
          : cubit.installedVersion(widget.cli, CliBinaryKind.adapter),
      l10n.cli.readinessVersionUnknown,
    );
    final busyAdapter = _locatingAdapter || installingAdapter;
    final showAdapterInstall =
        !adapterKnown && _settings?.adapterInstaller != null;

    return CliReadinessPathRow(
      label: l10n.cli.readinessRowAcp,
      fieldKey: AppKeys.acpAdapterPathFieldFor(widget.cli),
      storedPath: adapterStored,
      discoveredPath: remote ? '' : cubit.discoveredAcpAdapterPath(widget.cli),
      version: adapterVersion,
      onPersist: (value) async {
        if (scope != null) {
          await scope.readiness.setAcpAdapterPathOverride(
            scope.target.id,
            widget.cli.value,
            value,
          );
          if (!mounted) return;
          setState(() {
            _remoteAdapterPath = value.trim();
            _remoteAdapterKnown = _looksAbsolute(_remoteAdapterPath);
          });
          return;
        }
        await cubit.setAcpAdapterPathFor(widget.cli, value);
      },
      browseKey: AppKeys.acpAdapterBrowseButtonFor(widget.cli),
      onBrowse: (isRemote || busyAdapter) ? null : _pickAdapterFile,
      locateOrResetKey: adapterStored.trim().isEmpty
          ? AppKeys.acpAdapterLocateButtonFor(widget.cli)
          : AppKeys.acpAdapterResetButtonFor(widget.cli),
      locateLabel: l10n.cli.executablePathLocate,
      resetLabel: l10n.cli.executablePathReset,
      onLocateOrReset: busyAdapter
          ? null
          : (adapterStored.trim().isEmpty ? _locateAdapter : _resetAdapterPath),
      installKey: showAdapterInstall
          ? AppKeys.acpAdapterInstallButtonFor(widget.cli)
          : null,
      onInstall: showAdapterInstall
          ? () => _installOrUpgradeAdapter(upgrading: false)
          : null,
      installing: installingAdapter,
      upgradeKey: adapterUpdate
          ? AppKeys.acpAdapterUpgradeButtonFor(widget.cli)
          : null,
      onUpgrade: adapterUpdate
          ? () => _installOrUpgradeAdapter(upgrading: true)
          : null,
      locating: _locatingAdapter,
      enabled: true,
    );
  }
}

/// Default-transport pill: chat (ACP) on the left, terminal (PTY) on the right.
///
/// Mirrors the in-session toggle in
/// `pages/chat/session_workbench_view_toggle.dart` so settings and session use
/// the same visual language: 36×28 icon segments, main-colour active chip.
class _CliTransportPill extends StatelessWidget {
  const _CliTransportPill({required this.acp, required this.onChanged});

  final bool acp;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return TpSegmentedControl(
      totalSwitches: 2,
      initialLabelIndex: acp ? 0 : 1,
      labels: const ['', ''],
      icons: const [Icons.chat_bubble_outline_rounded, Icons.terminal_rounded],
      tooltips: [
        l10n.cli.transportDefaultChat,
        l10n.cli.transportDefaultTerminal,
      ],
      minHeight: 28,
      customWidths: const [36, 36],
      onToggle: (index) {
        if (index == null) return;
        final next = index == 0;
        if (next == acp) return;
        onChanged(next);
      },
    );
  }
}
