import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../cubits/automation_cubit.dart';
import '../../cubits/chat_cubit.dart';
import '../../cubits/cli_update_cubit.dart';
import '../../cubits/floating_workspace/floating_workspace_cubit.dart';
import '../../cubits/launch_profile_cubit.dart';
import '../../cubits/resource_manager_cubit.dart';
import '../../cubits/session/acp/acp_chat_runtime_cubit.dart';
import '../../cubits/session_preferences_cubit.dart';
import '../../widgets/home_storage_scope.dart';
import '../../cubits/workbench/workbench_cubit.dart';
import '../../cubits/workbench/workbench_tab.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/automation.dart';
import '../../models/automation_list_scope.dart';
import '../../models/cli_binary_kind.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../services/app/connection_mode_service.dart';
import '../../services/cli/cli_update_checker.dart';
import '../../services/cli/cli_update_plane.dart';
import '../../services/install/install_job_enqueue.dart';
import '../../services/install/install_job_registry.dart';
import '../../services/install/install_job_scope_resolver.dart';
import '../../services/remote/remote_cli_readiness.dart';
import '../../services/remote/remote_profile_context.dart';
import '../../services/resource_manager/process_metrics_service.dart';
import '../../services/resource_manager/pty_process_registry.dart';
import '../../services/resource_manager/resource_binding.dart';
import '../../services/resource_manager/resource_binding_adapter.dart';
import '../../services/resource_manager/resource_manager_lifecycle.dart';
import '../../services/resource_manager/resource_tree_merge.dart';
import '../../services/storage/home_storage.dart';
import '../../services/storage/home_target_controller.dart';
import '../../services/terminal/workspace_terminal_registry.dart';
import '../../services/terminal/workspace_terminal_run_service.dart';
import '../../services/workbench/workbench_shell_actions.dart';
import '../../services/workbench/workbench_shell_launcher.dart';
import '../../utils/logging/logger.dart';

import '../../widgets/app_toast/app_toast.dart';
import '../../widgets/cli/agent_catalog_scope.dart';
import '../../widgets/managed_provider/managed_provider_usage_status_item.dart';
import '../../widgets/workspace_status_bar/cli_updates_status_item.dart';
import '../../widgets/workspace_status_bar/progress_activities_status_item.dart';
import '../../widgets/workspace_status_bar/scheduled_tasks_status_item.dart';
import '../../widgets/workspace_status_bar/session_usage_progress_bridge.dart';
import '../../widgets/workspace_status_bar/storage_scan_progress_bridge.dart';
import '../../widgets/workspace_status_bar/resource_usage_status_item.dart';
import '../../widgets/workspace_status_bar/ssh_hosts_status_item.dart';
import '../../widgets/workspace_status_bar/workspace_status_bar.dart';
import '../../pages/automations/automation_editor_dialog.dart';
import '../../pages/automations/automations_dialog.dart';
import '../config/config_workspace.dart';
import 'home_workspace_global_section.dart';
import 'home_workspace_route.dart';
import 'home_workspace_tab_scope.dart';

/// App-global Resource Manager: cubit, bindings across all workspaces, status bar.
class GlobalResourceManagerHost extends StatefulWidget {
  const GlobalResourceManagerHost({required this.child, super.key});

  final Widget child;

  @override
  State<GlobalResourceManagerHost> createState() =>
      _GlobalResourceManagerHostState();
}

class _GlobalResourceManagerHostState extends State<GlobalResourceManagerHost> {
  late final ResourceManagerCubit _cubit;
  StreamSubscription<ChatState>? _chatSub;
  final Map<String, WorkspaceTerminalGroup> _groups = {};
  final Map<String, VoidCallback> _groupListeners = {};
  String? _lastChatBindingsSignature;
  var _automationGlobalLoaded = false;
  TerminalResourceHost? _terminalResources;
  CliUpdateCubit? _cliUpdateCubit;
  StreamSubscription<SessionPreferencesState>? _sessionPreferencesSub;
  StreamSubscription<StoragePlaneChange>? _homeStorageSub;
  bool _localDiscoveryHandled = false;
  String? _lastCliUpdatePlaneId;

  @override
  void initState() {
    super.initState();
    _cubit = ResourceManagerCubit(
      metricsService:
          ProcessMetricsService.debugOverrideFactory?.call() ??
          ProcessMetricsService(),
      registry: PtyProcessRegistry(),
      bindingsSource: _readBindings,
      killBinding: _killBinding,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_automationGlobalLoaded) {
      _automationGlobalLoaded = true;
      unawaited(context.read<AutomationCubit>().loadGlobal());
    }
    _bindTerminalResourceListener();
    _bindChatListener();
    _syncTerminalGroupListeners();
    _initCliUpdates();
  }

  void _bindTerminalResourceListener() {
    final next = AgentCatalogScope.maybeOf(
      context,
    )?.hostEnvironment.terminalResources;
    if (identical(next, _terminalResources)) return;
    _terminalResources?.changes.removeListener(_refreshBindings);
    _terminalResources = next;
    _terminalResources?.changes.addListener(_refreshBindings);
    _refreshBindings();
  }

  @override
  void dispose() {
    unawaited(_chatSub?.cancel());
    _chatSub = null;
    _terminalResources?.changes.removeListener(_refreshBindings);
    _terminalResources = null;
    _detachAllGroupListeners();
    unawaited(_cubit.close());
    unawaited(_sessionPreferencesSub?.cancel());
    _sessionPreferencesSub = null;
    unawaited(_homeStorageSub?.cancel());
    _homeStorageSub = null;
    unawaited(_cliUpdateCubit?.close());
    _cliUpdateCubit = null;
    super.dispose();
  }

  void _bindChatListener() {
    final chat = context.read<ChatCubit>();
    if (_chatSub != null) return;
    _lastChatBindingsSignature = _chatBindingsSignature(chat);
    _chatSub = chat.stream.listen((_) {
      final next = _chatBindingsSignature(chat);
      if (next == _lastChatBindingsSignature) return;
      _lastChatBindingsSignature = next;
      _syncTerminalGroupListeners();
      _refreshBindings();
    });
    _syncTerminalGroupListeners();
    _refreshBindings();
  }

  /// Cheap fingerprint of shell inventory ChatCubit owns (ignores transcript /
  /// agent-status noise that should not refresh Resource Manager).
  String _chatBindingsSignature(ChatCubit chat) {
    final buf = StringBuffer();
    for (final w in chat.state.workspaces) {
      buf.write(w.workspaceId);
      buf.write('\x1f');
      buf.write(w.effectiveDisplay);
      buf.write('\n');
    }
    for (final tab in chat.tabStore.openTabs) {
      buf.write(tab.workspaceId);
      buf.write('\x1f');
      buf.write(tab.sessionId);
      buf.write('\x1f');
      buf.write(tab.info.title);
      for (final e in tab.shells.entries) {
        buf.write('\x1f');
        buf.write(e.key);
        buf.write(':');
        buf.write(e.value.pid ?? 0);
        buf.write(e.value.isConnected || e.value.isRunning ? '1' : '0');
      }
      // Terminal-less ACP seats never land in shells; fingerprint their
      // inventory + pid + liveness so a start/reclaim refreshes the bindings.
      for (final e in tab.acpRuntimes.entries) {
        buf.write('\x1facp:');
        buf.write(e.key);
        buf.write(':');
        buf.write(e.value.agentPid ?? 0);
        buf.write(
          !e.value.isClosed && e.value.state.phase != AcpChatPhase.ended
              ? '1'
              : '0',
        );
      }
      buf.write('\n');
    }
    return buf.toString();
  }

  void _syncTerminalGroupListeners() {
    if (!mounted) return;
    final registry = context.read<WorkspaceTerminalRegistry>();
    final chat = context.read<ChatCubit>();
    final ids = <String>{
      for (final w in chat.state.workspaces) w.workspaceId,
      for (final t in chat.tabStore.openTabs)
        if (t.workspaceId.isNotEmpty) t.workspaceId,
    };
    for (final id in ids.toList()) {
      if (_groups.containsKey(id)) continue;
      final group = registry.groupFor(id);
      void listener() => _refreshBindings();
      group.addListener(listener);
      _groups[id] = group;
      _groupListeners[id] = listener;
    }
    final stale = _groups.keys.where((id) => !ids.contains(id)).toList();
    for (final id in stale) {
      final group = _groups.remove(id);
      final listener = _groupListeners.remove(id);
      if (group != null && listener != null) {
        group.removeListener(listener);
      }
    }
  }

  void _detachAllGroupListeners() {
    for (final entry in _groups.entries) {
      final listener = _groupListeners[entry.key];
      if (listener != null) entry.value.removeListener(listener);
    }
    _groups.clear();
    _groupListeners.clear();
  }

  List<ResourceBinding> _readBindings() {
    if (!mounted) return const [];
    final chat = context.read<ChatCubit>();
    final registry = context.read<WorkspaceTerminalRegistry>();
    final l10n = context.l10n;
    final profiles = context.read<LaunchProfileCubit>();

    final bindings = collectLiveResourceBindingsAllWorkspaces(
      workspaces: chat.state.workspaces,
      allTabs: chat.tabStore.openTabs,
      terminalRegistry: registry,
      sessionTitle: (tab) => resourceManagerSessionTitle(tab, l10n: l10n),
      usesPosixPaths: homeStorageOf(context).usesPosixPaths,
      memberName: (tab, memberId) {
        final teamId = tab.persistedSession?.sessionTeam.trim() ?? '';
        TeamProfile? team;
        if (teamId.isNotEmpty) {
          final profile = profiles.byId(teamId);
          if (profile is TeamProfile) team = profile;
        }
        return resourceManagerMemberName(
          tab: tab,
          memberId: memberId,
          team: team,
        );
      },
    );
    for (final resource in _terminalResources?.resources ?? const []) {
      bindings.add(
        ResourceBinding(
          key: 'service:${resource.id}',
          kind: ResourceBindingKind.hostedService,
          groupKey: 'hosted',
          groupLabel: '',
          title: resource.displayName,
          connected: resource.pid != null,
          serviceId: resource.id,
          livePid: resource.pid,
        ),
      );
    }
    return bindings;
  }

  void _refreshBindings() {
    if (!mounted || _cubit.isClosed) return;
    _cubit.syncRegistryFromBindings();
  }

  Future<void> _killBinding(String bindingKey) async {
    try {
      await killResourceManagerBinding(
        bindingKey: bindingKey,
        disconnectMemberShell: (sessionId, memberId) async {
          context.read<ChatCubit>().disconnectMemberShell(sessionId, memberId);
        },
        killWorkspaceShell: (workspaceId, entryId) async {
          final runService = context.read<WorkspaceTerminalRunService>();
          final group = context.read<WorkspaceTerminalRegistry>().groupFor(
            workspaceId,
          );
          runService.handleEntryClosed(entryId);
          group.removeEntry(entryId);
          final floating = context.read<FloatingWorkspaceCubit>();
          floating.setActiveWorkspace(workspaceId);
          unawaited(
            context.read<WorkbenchCubit>().close(
              workspaceId,
              WorkbenchTabId.shell(entryId),
            ),
          );
        },
        closeAcpSeat: (sessionId, memberId) async {
          context.read<ChatCubit>().discardAcpSeat(sessionId, memberId);
        },
        stopHostedService: (serviceId) async {
          await _terminalResources?.stop(serviceId);
        },
      );
      _refreshBindings();
    } catch (e) {
      if (mounted) {
        AppToast.show(
          context,
          message: context.l10n.resource.managerKillFailed,
          variant: TpToastVariant.error,
        );
      }
      rethrow;
    }
  }

  Future<void> _editAutomation(Automation automation) async {
    final cubit = context.read<AutomationCubit>();
    final saved = await AutomationEditorDialog.show(
      context,
      initial: automation,
      kind: kindForAutomation(automation),
      workspaceId: automation.workspaceId,
      sessionId: automation.sessionId,
    );
    if (saved != null && mounted) {
      await cubit.reloadPreservingScope();
    }
  }

  /// Floating terminal for one saved SSH host (status-bar Remote Hosts panel).
  void _openSshHostTerminal(String profileId, String routeWorkspaceId) {
    final chat = context.read<ChatCubit>();
    final workspaceId = routeWorkspaceId.trim().isNotEmpty
        ? routeWorkspaceId.trim()
        : chat.tabStore.activeWorkspaceId.trim();
    if (workspaceId.isEmpty) {
      AppToast.show(
        context,
        message: context.l10n.ssh.hostsOpenTerminalNoWorkspace,
        variant: TpToastVariant.warning,
      );
      return;
    }
    unawaited(
      context.read<WorkbenchShellLauncher>().openSshProfileTerminal(
        workspaceId: workspaceId,
        profileId: profileId,
        sshConnectFailedMessage:
            context.l10n.workspace.terminalSshConnectFailed,
        mounted: () => mounted,
      ),
    );
  }

  void _navigateLeaf(ResourceTreeLeafVm leaf) {
    final workspaceId = leaf.workspaceId?.trim() ?? '';
    if (workspaceId.isEmpty) return;

    HomeTabScope.openInTab(context, workspaceId, activate: true);

    final workbench = context.read<WorkbenchCubit>();
    final chat = context.read<ChatCubit>();

    switch (leaf.kind) {
      case ResourceBindingKind.hostedService:
        return;
      case ResourceBindingKind.chatMember:
      case ResourceBindingKind.acpMember:
        final sessionId = leaf.sessionId?.trim() ?? '';
        final memberId = leaf.memberId?.trim() ?? '';
        if (sessionId.isEmpty) return;
        workbench.openSession(workspaceId, sessionId, preview: false);
        WorkbenchShellActions.selectResolved(
          workbench: workbench,
          chat: chat,
          workspaceId: workspaceId,
          tabScopeId: workspaceId,
          tab: WorkbenchTabId.session(sessionId),
        );
        if (memberId.isNotEmpty) chat.selectMember(memberId);
      // Keep whatever chat/terminal surface the session already shows
      // (do not force terminal like a process-manager jump).
      case ResourceBindingKind.workspaceShell:
        final entryId = leaf.shellEntryId?.trim() ?? '';
        if (entryId.isEmpty) return;
        final group = context.read<WorkspaceTerminalRegistry>().groupFor(
          workspaceId,
        );
        group.activeId = entryId;
        final floating = context.read<FloatingWorkspaceCubit>();
        floating.ensureOpen();
        floating.setActiveWorkspace(workspaceId);
        context.read<WorkbenchCubit>().openShell(
          workspaceId,
          entryId,
          activate: true,
        );
    }
  }

  void _initCliUpdates() {
    if (_cliUpdateCubit != null) return;
    if (TpSidebarScope.maybeOf(context)?.isMobile ?? false) return;
    final registry = AgentCatalogScope.maybeOf(context);
    if (registry == null) return;

    final checker = CliUpdateChecker(registry: registry);
    _cliUpdateCubit = CliUpdateCubit(check: checker.check);

    final preferences = context.read<SessionPreferencesCubit>();
    _localDiscoveryHandled = preferences.localDiscoveryCompleted;
    _sessionPreferencesSub = preferences.stream.listen((_) {
      if (!preferences.localDiscoveryCompleted || _localDiscoveryHandled) {
        return;
      }
      _localDiscoveryHandled = true;
      _scheduleCliUpdateCheck();
    });

    // A home-plane swap can happen without this widget rebuilding (neither
    // ConnectionModeService nor HomeTargetController is a listenable), so react
    // to the storage plane stream directly; the build-time plane-id check stays
    // as a cheap secondary path.
    _homeStorageSub = homeStorageOf(context).changes.listen((_) {
      _scheduleCliUpdateCheck();
    });

    // Seed the build-time plane guard so the first build does not schedule a
    // second full check after the initial one below.
    _lastCliUpdatePlaneId = _currentCliUpdatePlaneId();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scheduleCliUpdateCheck();
    });
  }

  String _currentCliUpdatePlaneId() {
    final mode = context.read<ConnectionModeService>();
    return cliUpdatePlaneIdFor(
      isRemote: mode.isRemoteWorkPlane,
      isTermux: mode.isTermuxMode,
      sshProfileId: remoteSshProfileFromContext(context)?.id,
    );
  }

  CliUpdatePlane _currentCliUpdatePlane() {
    final mode = context.read<ConnectionModeService>();
    final profile = remoteSshProfileFromContext(context);
    final planeId = cliUpdatePlaneIdFor(
      isRemote: mode.isRemoteWorkPlane,
      isTermux: mode.isTermuxMode,
      sshProfileId: profile?.id,
    );

    if (!mode.isRemoteWorkPlane) {
      final preferences = context.read<SessionPreferencesCubit>();
      final probe = CliVersionProbe();
      return LocalCliUpdatePlane(
        id: planeId,
        executablePathOf: (cli) {
          final configured = preferences.configuredExecutablePath(cli).trim();
          return configured.isNotEmpty
              ? configured
              : preferences.discoveredExecutablePath(cli).trim();
        },
        probe: probe.installed,
        onResolved: (cli, installed, latest) {
          preferences.mergeBinaryVersion(
            cli: cli,
            kind: CliBinaryKind.cli,
            installed: installed,
            latest: latest,
          );
        },
      );
    }

    if (profile == null) {
      return RemoteCliUpdatePlane(
        id: planeId,
        remoteInstalledVersionOf: _noRemoteVersion,
      );
    }
    final readiness = context.read<RemoteCliReadinessService>();
    final target = mode.isTermuxMode
        ? RuntimeTarget.termux()
        : RuntimeTarget.ssh(profile.id, label: profile.name);
    return RemoteCliUpdatePlane(
      id: planeId,
      remoteInstalledVersionOf: (cli) async {
        final result = await readiness.probe(
          target: target,
          cli: cli,
          includeVersion: true,
        );
        return result is RemoteCliReady ? result.version : null;
      },
    );
  }

  void _scheduleCliUpdateCheck() {
    unawaited(_refreshCliUpdates());
  }

  Future<void> _refreshCliUpdates() {
    final cubit = _cliUpdateCubit;
    if (cubit == null || !mounted) return Future<void>.value();
    final plane = _currentCliUpdatePlane();
    _lastCliUpdatePlaneId = plane.id;
    if (cubit.state.planeId != null && cubit.state.planeId != plane.id) {
      cubit.clear();
    }
    return cubit.check(plane);
  }

  Future<void> _updateCli(AgentId cli) async {
    final cubit = _cliUpdateCubit;
    if (cubit == null || !mounted || cubit.state.isUpdating(cli)) return;
    final jobs = context.read<InstallJobRegistry>();
    final isRemote = context.read<ConnectionModeService>().isRemoteWorkPlane;
    final scope = installJobScopeForProfile(
      remoteSshProfileFromContext(context),
    );
    final title = context.l10n.cli.installUpgrading;
    final plane = _currentCliUpdatePlane();

    cubit.markUpdating(cli, true);
    try {
      final result = await jobs.installCli(
        cli: cli,
        scope: scope,
        title: title,
      );
      if (!mounted || !result.success) return;

      final path = result.executablePath?.trim() ?? '';
      if (!isRemote && path.isNotEmpty) {
        // Keep the settings card and future probes on the freshly installed
        // binary, including when the installer put it somewhere new.
        final preferences = context.read<SessionPreferencesCubit>();
        preferences.mergeLocatedExecutables({cli: path});
        await preferences.setCliExecutablePathFor(cli, path);
      }

      final installed = await plane.installedVersion(cli);
      cubit.applyInstalledVersion(cli, installed);
    } on Object catch (error) {
      appLogger.w(
        '[cli-update] failed to start update for ${cli.value}: $error',
      );
    } finally {
      cubit.markUpdating(cli, false);
    }
  }

  Future<void> _updateAllClis() async {
    final cubit = _cliUpdateCubit;
    if (cubit == null || !mounted) return;
    final clis = [for (final entry in cubit.state.entries) entry.cli];
    await Future.wait(clis.map(_updateCli));
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = TpSidebarScope.maybeOf(context)?.isMobile ?? false;
    final workspaceId = HomeWorkspaceRoute.workspaceId(
      GoRouterState.of(context).uri.toString(),
    );
    final homeController = context.read<HomeTargetController>();
    final cliUpdateCubit = _cliUpdateCubit;
    if (cliUpdateCubit != null) {
      final planeId = _currentCliUpdatePlaneId();
      if (planeId != _lastCliUpdatePlaneId) {
        _lastCliUpdatePlaneId = planeId;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _scheduleCliUpdateCheck();
        });
      }
    }

    final workspaceStatusBar = WorkspaceStatusBar(
      leadingItems: [
        ManagedProviderUsageStatusItem(
          onManage: () => context.go(
            HomeGlobalView.managedProviders.homeLocation,
          ),
        ),
      ],
      trailingItems: [
        ScheduledTasksStatusItem(
          onEditAutomation: (automation) =>
              unawaited(_editAutomation(automation)),
          onManage: () => unawaited(
            showAutomationsPanelDialog(
              context,
              listScope: const AutomationListScope.all(),
              allowCreate: false,
            ),
          ),
        ),
        if (cliUpdateCubit != null)
          CliUpdatesStatusItem(
            onRefresh: _refreshCliUpdates,
            onUpdate: _updateCli,
            onUpdateAll: _updateAllClis,
          ),
        ProgressActivitiesStatusItem(workspaceId: workspaceId),
        ResourceUsageStatusItem(),
        SshHostsStatusItem(
          // Hide the current home storage-pool connection from the
          // workload host list; it is still connectable for boot /
          // disconnected-banner reconnect.
          homeSshProfileId: () => homeController.current.sshProfileId,
          onManage: () => openSshProfilesManagement(context),
          onOpenTerminal: (profileId) =>
              _openSshHostTerminal(profileId, workspaceId ?? ''),
        ),
      ],
    );

    return BlocProvider<ResourceManagerCubit>.value(
      value: _cubit,
      child: ResourceManagerNavigateScope(
        onNavigateLeaf: _navigateLeaf,
        child: Column(
          children: [
            Expanded(child: widget.child),
            if (!isMobile)
              SessionUsageProgressBridge(
                child: StorageScanProgressBridge(
                  child: cliUpdateCubit == null
                      ? workspaceStatusBar
                      : BlocProvider<CliUpdateCubit>.value(
                          value: cliUpdateCubit,
                          child: workspaceStatusBar,
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Future<String?> _noRemoteVersion(AgentId cli) async => null;

/// Exposes navigate callback to descendants (status-bar item resolves at build).
class ResourceManagerNavigateScope extends InheritedWidget {
  const ResourceManagerNavigateScope({
    required this.onNavigateLeaf,
    required super.child,
    super.key,
  });

  final void Function(ResourceTreeLeafVm leaf) onNavigateLeaf;

  static void Function(ResourceTreeLeafVm leaf)? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<ResourceManagerNavigateScope>()
        ?.onNavigateLeaf;
  }

  @override
  bool updateShouldNotify(ResourceManagerNavigateScope oldWidget) =>
      onNavigateLeaf != oldWidget.onNavigateLeaf;
}
