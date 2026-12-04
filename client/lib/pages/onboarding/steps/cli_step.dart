import 'package:teampilot/services/cli/remote_cli_locator.dart';
import 'package:teampilot_common/agent_id.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';
import '../../../widgets/app_toast/app_toast.dart';

import '../../../cubits/session_preferences_cubit.dart';
import '../../../cubits/ssh_profile_cubit.dart';
import '../../../cubits/termux_cubit.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../../models/install_job/install_job_key.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import '../../../services/app/connection_mode_service.dart';
import '../../../services/cli/cli_executable_discovery.dart';
import '../../../services/cli/cli_display_name.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../../../services/install/install_job_enqueue.dart';
import '../../../services/install/install_job_keys.dart';
import '../../../services/install/install_job_registry.dart';
import '../../../services/install/install_job_scope_resolver.dart';
import '../../../services/ssh/ssh_client_factory.dart';
import '../../../services/termux/termux_transport_profile.dart';
import 'onboarding_cli_row.dart';
import 'onboarding_step_scaffold.dart';

class OnboardingCliStep extends StatefulWidget {
  const OnboardingCliStep({super.key, this.isActive = true});

  final bool isActive;

  @override
  State<OnboardingCliStep> createState() => _OnboardingCliStepState();
}

class _OnboardingCliStepState extends State<OnboardingCliStep> {
  final _controllers = <AgentId, TextEditingController>{};
  final _persistDebouncers = <AgentId, Timer>{};
  final _detectedPaths = <AgentId, String?>{};
  final _detecting = ValueNotifier(false);
  final _busy = ValueNotifier(false);
  var _hasStartedDetect = false;
  String? _detectError;

  @override
  void initState() {
    super.initState();
    if (widget.isActive) {
      _startDetectIfNeeded();
    }
  }

  @override
  void didUpdateWidget(OnboardingCliStep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _startDetectIfNeeded();
    }
  }

  void _startDetectIfNeeded() {
    if (_hasStartedDetect) return;
    _hasStartedDetect = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_detect());
    });
  }

  @override
  void dispose() {
    for (final timer in _persistDebouncers.values) {
      timer.cancel();
    }
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    _detecting.dispose();
    _busy.dispose();
    super.dispose();
  }

  AgentCapabilityCatalog get _registry => AgentCatalogScope.of(context);

  List<kernel.AgentDefinition> get _launchable => _registry.launchable.toList();

  TextEditingController _controllerFor(AgentId cli) =>
      _controllers.putIfAbsent(cli, TextEditingController.new);

  bool _supportsInstall(AgentId cli) =>
      _registry.capability<CliExecutableCapability>(cli)?.supportsInstaller ??
      false;

  InstallJobKey _installJobKey(AgentId cli) {
    final connectionMode = context.read<ConnectionModeService>();
    final profile = connectionMode.isTermuxMode
        ? _termuxProfile(context)
        : context.read<SshProfileCubit>().state.selectedProfile;
    final scope = installJobScopeForProfile(profile);
    return InstallJobKeys.cli(cli.value, scope: scope);
  }

  void _syncBusy() {
    final registry = context.read<InstallJobRegistry>();
    final installing = _launchable.any(
      (def) => registry.isRunning(_installJobKey(def.id)),
    );
    _busy.value = _detecting.value || installing;
  }

  Future<void> _detect() async {
    _detectError = null;
    _detecting.value = true;
    _syncBusy();
    try {
      final prefs = context.read<SessionPreferencesCubit>();
      var seeded = false;
      for (final def in _launchable) {
        final cli = def.id;
        final configured = prefs.configuredExecutablePath(cli).trim();
        final known = configured.isNotEmpty
            ? configured
            : prefs.discoveredExecutablePath(cli);
        if (known.isEmpty) continue;
        _controllerFor(cli).text = known;
        if (_detectedPaths[cli] != known) {
          _detectedPaths[cli] = known;
          seeded = true;
        }
      }
      // Controllers update fields without setState; only refresh status icons.
      if (seeded && mounted) setState(() {});

      final mode = context.read<ConnectionModeService>();
      final discovery = CliExecutableDiscovery(registry: _registry);
      final Map<AgentId, String> located;
      if (mode.isRemoteWorkPlane) {
        final profile = mode.isTermuxMode
            ? _termuxProfile(context)
            : context.read<SshProfileCubit>().state.selectedProfile;
        if (profile == null) {
          located = const {};
        } else {
          located = await _locateRemoteAll(
            profile,
            context.read<SshClientFactory>(),
            discovery,
          );
        }
      } else {
        located = await discovery.locateLocal(includeShellFallback: false);
      }
      if (!mounted) return;

      final toPersist = <AgentId, String>{};
      var pathsChanged = false;
      for (final def in _launchable) {
        final cli = def.id;
        final path = located[cli]?.trim() ?? '';
        if (path.isEmpty) continue;
        if (_controllerFor(cli).text != path) {
          _controllerFor(cli).text = path;
        }
        if (_detectedPaths[cli] != path) {
          _detectedPaths[cli] = path;
          pathsChanged = true;
        }
        toPersist[cli] = path;
      }
      prefs.mergeLocatedExecutables(located);
      await prefs.setCliExecutablePaths(toPersist);
      if (!mounted) return;
      _detecting.value = false;
      _syncBusy();
      if (pathsChanged) setState(() {});
    } on Object catch (error) {
      if (!mounted) return;
      _detecting.value = false;
      _syncBusy();
      setState(() => _detectError = error.toString());
    }
  }

  Future<void> _persistPath(AgentId cli, String value) {
    return context.read<SessionPreferencesCubit>().setCliExecutablePathFor(
      cli,
      value,
    );
  }

  Future<void> _install(AgentId cli) async {
    if (_busy.value || !_supportsInstall(cli)) return;
    _syncBusy();
    setState(() => _detectError = null);
    try {
      final connectionMode = context.read<ConnectionModeService>();
      final sshProfile = connectionMode.isTermuxMode
          ? _termuxProfile(context)
          : context.read<SshProfileCubit>().state.selectedProfile;
      final def = _registry.tryGet(cli);
      final cliLabel = def != null
          ? cliDisplayName(def.id, context.l10n, registry: _registry)
          : cli.value;
      final scope = installJobScopeForProfile(sshProfile);
      final registry = context.read<InstallJobRegistry>();
      final result = await registry.installCli(
        cli: cli,
        scope: scope,
        title: connectionMode.isRemoteWorkPlane
            ? 'Install $cliLabel on ${sshProfile?.host ?? 'remote host'}'
            : 'Install $cliLabel',
        historyMessageFor: (installResult) => installResult.success
            ? '$cliLabel installed'
            : installResult.message,
        onSucceeded: (installResult) async {
          final path = installResult.executablePath?.trim() ?? '';
          if (path.isEmpty) return;
          await _persistPath(cli, path);
          if (mounted) {
            _controllerFor(cli).text = path;
            setState(() {
              _detectedPaths[cli] = path;
              _detectError = null;
            });
          }
        },
      );
      if (!mounted) return;
      final path = result.executablePath?.trim() ?? '';
      if (result.success && path.isEmpty) {
        await _detect();
      }
      if (!mounted) return;
      AppToast.show(
        context,
        message: result.message,
        variant: result.success ? TpToastVariant.success : TpToastVariant.error,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _detectError = error.toString());
      AppToast.show(
        context,
        message: error.toString(),
        variant: TpToastVariant.error,
      );
    } finally {
      if (mounted) {
        _syncBusy();
        setState(() {});
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final launchable = _launchable;
    final registry = context.read<InstallJobRegistry>();

    return OnboardingStepScaffold(
      title: l10n.onboarding.cliTitle,
      subtitle: l10n.onboarding.cliSubtitle,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: _detecting,
            builder: (context, detecting, _) {
              if (!detecting && _detectError == null) {
                return const SizedBox.shrink();
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_detectError != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          _detectError!,
                          style: TpTextStyles.of(context).mutedMd.copyWith(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    if (detecting)
                      Row(
                        children: [
                          SizedBox(
                            width: context.tpIconSizes.md,
                            height: context.tpIconSizes.md,
                            child: const CircularProgressIndicator(
                              strokeWidth: 2,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              l10n.onboarding.cliScanning,
                              style: TpTextStyles.of(context).mutedMd,
                            ),
                          ),
                        ],
                      ),
                    if (detecting) ...[
                      const SizedBox(height: 8),
                      const LinearProgressIndicator(minHeight: 2),
                    ],
                  ],
                ),
              );
            },
          ),
          TpCard.outlined(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < launchable.length; i++) ...[
                  OnboardingCliRow(
                    definition: launchable[i],
                    label: cliDisplayName(
                      launchable[i].id,
                      l10n,
                      registry: AgentCatalogScope.of(context),
                    ),
                    controller: _controllerFor(launchable[i].id),
                    detectedPath: _detectedPaths[launchable[i].id],
                    supportsInstall: _supportsInstall(launchable[i].id),
                    installing: registry.isRunning(
                      _installJobKey(launchable[i].id),
                    ),
                    busyListenable: _busy,
                    onPathChanged: (value) {
                      final trimmed = value.trim();
                      final next = trimmed.isEmpty ? null : trimmed;
                      if (_detectedPaths[launchable[i].id] != next) {
                        setState(() {
                          _detectError = null;
                          _detectedPaths[launchable[i].id] = next;
                        });
                      } else if (_detectError != null) {
                        setState(() => _detectError = null);
                      }
                      _persistDebouncers[launchable[i].id]?.cancel();
                      _persistDebouncers[launchable[i].id] = Timer(
                        const Duration(milliseconds: 300),
                        () => unawaited(_persistPath(launchable[i].id, value)),
                      );
                    },
                    onInstall: () => unawaited(_install(launchable[i].id)),
                  ),
                  if (i < launchable.length - 1) const Divider(height: 1),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: ValueListenableBuilder<bool>(
              valueListenable: _busy,
              builder: (context, busy, _) {
                return OutlinedButton.icon(
                  onPressed: busy ? null : _detect,
                  icon: TpAnimatedIcon(
                    icon: Icons.refresh,
                    size: context.tpIconSizes.md,
                    loading: busy,
                  ),
                  label: Text(l10n.onboarding.cliRedetect),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

SshProfile? _termuxProfile(BuildContext context) {
  final config = context.read<TermuxCubit>().state.config;
  return config == null ? null : termuxTransportProfile(config);
}

Future<Map<AgentId, String>> _locateRemoteAll(
  SshProfile profile,
  SshClientFactory clientFactory,
  CliExecutableDiscovery discovery,
) async {
  await clientFactory.ensureStorageConnected(profile);
  return discovery.locateRemote(
    run: RemoteCliLocator.runnerForStorage(clientFactory, profile),
  );
}
