import 'dart:async';

import '../cubits/app_provider_cubit.dart';
import '../cubits/ai_feature_settings_cubit.dart';
import '../cubits/chat_cubit.dart';
import '../cubits/cli_presets_cubit.dart';
import '../cubits/discovery_settings_cubit.dart';
import '../cubits/extension_cubit.dart';
import '../cubits/launch_profile_cubit.dart';
import '../cubits/layout_cubit.dart';
import '../cubits/llm_config_cubit.dart';
import '../cubits/managed_provider_cubit.dart';
import '../cubits/managed_provider_usage_cubit.dart';
import '../cubits/mcp_cubit.dart';
import '../cubits/plugin_cubit.dart';
import '../cubits/skill_cubit.dart';
import '../cubits/ssh_profile_cubit.dart';
import '../models/layout_preferences.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../models/workspace.dart';
import '../repositories/app_settings_repository.dart';
import '../repositories/session_repository.dart';
import '../router/app_router.dart';
import '../services/workspace/workspace_icon_warmup.dart';
import '../services/expert_hub/expert_hub_catalog.dart';
import '../services/home_workspace/home_workspace_ui_cache.dart';
import '../services/storage/home_storage.dart';
import '../services/storage/launch_profile_provisioner.dart';
import '../utils/ui/yield_ui_frame.dart';
import '../services/team_config/default_workspace_service.dart';
import '../utils/logging/logger.dart';

typedef BootLog = void Function(String message);

/// Orchestrates app-data loading: workspace index first, everything else warm.
abstract final class AppDataBootstrap {
  AppDataBootstrap._();

  /// Hydrates the control-plane managed-provider catalog and its cached usage.
  ///
  /// This is intentionally a separate, non-fatal phase. Managed Provider
  /// state is useful as soon as it is available, but a corrupt/unavailable
  /// usage cache must never prevent the rest of the application from booting.
  static Future<void> hydrateManagedProviderData({
    required BootLog boot,
    required ManagedProviderCubit managedProviderCubit,
    required ManagedProviderUsageCubit managedProviderUsageCubit,
  }) async {
    final phaseSw = Stopwatch()..start();
    boot('managedProviderUsage hydration start');
    try {
      await managedProviderCubit.load();
      await managedProviderUsageCubit.load();
      boot(
        'managedProviderUsage hydration complete '
        '+${phaseSw.elapsedMilliseconds}ms',
      );
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[boot] managedProviderUsage hydration failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Reloads control-plane managed-provider state after a home-context switch.
  /// The Cubit instances are deliberately supplied by the caller and are
  /// never recreated during a reload.
  static Future<void> reloadManagedProviderData({
    required BootLog boot,
    required ManagedProviderCubit managedProviderCubit,
    required ManagedProviderUsageCubit managedProviderUsageCubit,
  }) async {
    await _timed(boot, 'managedProviders', managedProviderCubit.reload);
    await _timed(
      boot,
      'managedProviderUsage',
      managedProviderUsageCubit.reload,
    );
  }

  /// Hydrates launch profiles + workspace index before the home shell is shown.
  static Future<void> hydrateNativeHomeIndex({
    required BootLog boot,
    required LaunchProfileCubit teamCubit,
    required ChatCubit chatCubit,
    required SessionRepository sessionRepo,
    required LayoutCubit layoutCubit,
    required HomeStorage storage,
    RuntimeTarget? home,
    ExpertHubCatalog? expertHubCatalog,
  }) async {
    await Future.wait([
      _timed(boot, 'launchProfiles', () => teamCubit.load(bootSilent: true)),
      _timed(
        boot,
        'loadWorkspaceIndex',
        () => chatCubit.loadWorkspaceIndex(sessionRepo),
      ),
    ]);
    await _reapplyWorkspaceEntry(
      boot: boot,
      layoutCubit: layoutCubit,
      chatCubit: chatCubit,
    );

    boot(
      'hydrateNativeHomeIndex index ready '
      'workspaces=${chatCubit.state.workspaces.length} '
      'identities=${teamCubit.state.identities.length}',
    );

    await _seedDefaultWorkspace(
      boot: boot,
      teamCubit: teamCubit,
      chatCubit: chatCubit,
      sessionRepo: sessionRepo,
      layoutCubit: layoutCubit,
      storage: storage,
      home: home,
      expertHubCatalog: expertHubCatalog,
    );
  }

  static Future<void> _seedDefaultWorkspace({
    required BootLog boot,
    required LaunchProfileCubit teamCubit,
    required ChatCubit chatCubit,
    required SessionRepository sessionRepo,
    required LayoutCubit layoutCubit,
    required HomeStorage storage,
    RuntimeTarget? home,
    ExpertHubCatalog? expertHubCatalog,
  }) async {
    await _ensureDefaultWorkspace(
      boot,
      teamCubit: teamCubit,
      chatCubit: chatCubit,
      sessionRepo: sessionRepo,
      storage: storage,
      home: home,
      expertHubCatalog: expertHubCatalog,
    );
    await _reapplyWorkspaceEntry(
      boot: boot,
      layoutCubit: layoutCubit,
      chatCubit: chatCubit,
    );
    boot(
      'defaultWorkspaceSeed complete '
      'workspaces=${chatCubit.state.workspaces.length}',
    );
  }

  static Future<void> _reapplyWorkspaceEntry({
    required BootLog boot,
    required LayoutCubit layoutCubit,
    required ChatCubit chatCubit,
  }) async {
    final preferences = layoutCubit.state.preferences;
    reapplyWorkspaceEntryFromPreferences(
      preferences,
      knownWorkspaceIds: {
        for (final workspace in chatCubit.state.workspaces)
          workspace.workspaceId,
      },
    );

    if (preferences.workspaceEntryMode == WorkspaceEntryMode.lastWorkspace) {
      final workspaceId = preferences.lastOpenedWorkspaceId.trim();
      if (workspaceId.isNotEmpty &&
          chatCubit.state.workspaces.any((w) => w.workspaceId == workspaceId)) {
        await _timed(
          boot,
          'prefetchSessionsForEntryWorkspace',
          () => chatCubit.ensureSessionsForWorkspace(workspaceId),
        );
      }
    }
  }

  /// SSH home reinstall + parallel team/workspace index — blocks until the home
  /// shell can list workspaces and identities. Sessions load on demand.
  ///
  /// When [reinstallSshHome] is false (home was just rebound via switch-home),
  /// skip the extra dispose/rebind — Connect already holds a live storage pool.
  static Future<void> bootstrapHomeIndex({
    required BootLog boot,
    required SshProfileCubit sshProfileCubit,
    required LaunchProfileCubit teamCubit,
    required ChatCubit chatCubit,
    required SessionRepository sessionRepo,
    required LayoutCubit layoutCubit,
    required bool isSshMode,
    required String? homeSshProfileId,
    required bool Function(String id) sshProfileExists,
    required Future<void> Function() reinstallStorageContext,
    required HomeStorage storage,
    RuntimeTarget? home,
    bool reinstallSshHome = true,
    ExpertHubCatalog? expertHubCatalog,
  }) async {
    final phaseSw = Stopwatch()..start();
    boot('bootstrapHomeIndex start');

    final sshLoad = sshProfileCubit.load();

    if (isSshMode) {
      await sshLoad;
      boot('bootstrapHomeIndex ssh profiles loaded');
      if (reinstallSshHome &&
          homeSshProfileId != null &&
          sshProfileExists(homeSshProfileId)) {
        boot('bootstrapHomeIndex reinstalling home storage context (ssh)');
        await reinstallStorageContext();
        boot('bootstrapHomeIndex home storage context reinstalled');
      }
      await Future.wait([
        _timed(boot, 'launchProfiles', () => teamCubit.load(bootSilent: true)),
        _timed(
          boot,
          'loadWorkspaceIndex',
          () => chatCubit.loadWorkspaceIndex(sessionRepo),
        ),
      ]);
    } else {
      await Future.wait([
        _timed(boot, 'launchProfiles', () => teamCubit.load(bootSilent: true)),
        _timed(
          boot,
          'loadWorkspaceIndex',
          () => chatCubit.loadWorkspaceIndex(sessionRepo),
        ),
      ]);
      unawaited(_timed(boot, 'sshProfiles', () => sshLoad));
    }

    await _reapplyWorkspaceEntry(
      boot: boot,
      layoutCubit: layoutCubit,
      chatCubit: chatCubit,
    );

    await _seedDefaultWorkspace(
      boot: boot,
      teamCubit: teamCubit,
      chatCubit: chatCubit,
      sessionRepo: sessionRepo,
      layoutCubit: layoutCubit,
      storage: storage,
      home: home,
      expertHubCatalog: expertHubCatalog,
    );

    boot(
      'bootstrapHomeIndex complete +${phaseSw.elapsedMilliseconds}ms '
      'workspaces=${chatCubit.state.workspaces.length} '
      'sessions=${chatCubit.state.sessions.length}',
    );
  }

  /// Host config the home shell itself reads (provider rows). Model catalogs
  /// are composer-only and load with [warmAuxiliaryData] instead: the home
  /// page has no model picker, so they must not hold the splash.
  static Future<void> warmShellConfig({
    required BootLog boot,
    required AppProviderCubit appProviderCubit,
  }) async {
    await _timed(
      boot,
      'appProvider',
      () => appProviderCubit.load(reconcileCredentials: false),
    );
    await yieldUiFrame();
  }

  /// Plugins, skills, llm config, extensions, and team resource syncs. Boot
  /// fires this without awaiting; a home reload awaits it so the shell never
  /// shows a team whose plugins/MCP servers are still unsynced.
  static Future<void> warmAuxiliaryData({
    required BootLog boot,
    required LlmConfigCubit llmConfigCubit,
    required AppProviderCubit appProviderCubit,
    required LaunchProfileCubit teamCubit,
    required PluginCubit pluginCubit,
    required SkillCubit skillCubit,
    required McpCubit mcpCubit,
    required ExtensionCubit extensionCubit,
  }) async {
    final phaseSw = Stopwatch()..start();
    boot('warmAuxiliaryData start');

    // Independent catalogs: overlap their round trips. Team syncs below need
    // the installed plugin/MCP lists, so they form a second phase.
    await Future.wait([
      _timed(boot, 'llmConfig', llmConfigCubit.load),
      _timed(boot, 'plugins', pluginCubit.load),
      _timed(boot, 'skills', skillCubit.loadAll),
      _timed(boot, 'mcp', () => mcpCubit.loadAll()),
      _timed(boot, 'extensions', extensionCubit.loadForBootstrap),
    ]);
    await yieldUiFrame();

    await Future.wait([
      _timed(
        boot,
        'appProviderCredentials',
        () => appProviderCubit.reconcileCredentials(),
      ),
      _timed(
        boot,
        'syncTeamPlugins',
        () => teamCubit.syncSelectedTeamPlugins(
          installed: pluginCubit.state.installed,
        ),
      ),
      _timed(
        boot,
        'syncTeamMcp',
        () => teamCubit.syncSelectedTeamMcp(installed: mcpCubit.state.servers),
      ),
    ]);

    boot('warmAuxiliaryData complete +${phaseSw.elapsedMilliseconds}ms');
    await yieldUiFrame();
  }

  /// SSH profiles, CLI presets, feature flags, and onboarding gate — must
  /// finish before the router mounts so no second spinner appears on entry.
  static Future<bool> prepareInteractiveShell({
    required BootLog boot,
    required AppSettingsRepository appSettings,
    required SshProfileCubit sshProfileCubit,
    required CliPresetsCubit cliPresetsCubit,
    required AiFeatureSettingsCubit aiFeatureSettingsCubit,
    required DiscoverySettingsCubit discoverySettingsCubit,
    required HomeWorkspaceUiCache homeWorkspaceUiCache,
    required HomeStorage storage,
    required List<Workspace> workspaces,
  }) async {
    final phaseSw = Stopwatch()..start();
    boot('prepareInteractiveShell start');

    // Independent small reads: run them together so the SSH round trips
    // overlap instead of stacking one after another.
    await Future.wait([
      _timed(boot, 'sshProfiles', () => sshProfileCubit.load()),
      _timed(boot, 'cliPresets', cliPresetsCubit.load),
      _timed(boot, 'aiFeatureSettings', aiFeatureSettingsCubit.load),
      _timed(boot, 'discoverySettings', discoverySettingsCubit.load),
      _timed(boot, 'homeWorkspaceUi', homeWorkspaceUiCache.warm),
    ]);
    await yieldUiFrame();

    // Icon caches are pure warm-up: the shell paints with placeholders and the
    // icons stream in, so this must not hold the splash.
    unawaited(() async {
      final sw = Stopwatch()..start();
      try {
        await WorkspaceIconWarmup.warm(workspaces, storage: storage);
      } on Object catch (error, stackTrace) {
        appLogger.w(
          '[boot] workspace icon warm failed',
          error: error,
          stackTrace: stackTrace,
        );
      } finally {
        appLogger.i(
          '[boot] workspaceIcons +${sw.elapsedMilliseconds}ms (background)',
        );
      }
    }());

    await yieldUiFrame();

    final showOnboarding = !(await appSettings.loadHasCompletedOnboarding());
    boot(
      'prepareInteractiveShell complete +${phaseSw.elapsedMilliseconds}ms '
      'showOnboarding=$showOnboarding',
    );
    return showOnboarding;
  }

  /// Full reload after home-target or SSH-profile switch.
  static Future<void> reloadAll({
    required BootLog boot,
    required SshProfileCubit sshProfileCubit,
    required LlmConfigCubit llmConfigCubit,
    required AppProviderCubit appProviderCubit,
    required LaunchProfileCubit teamCubit,
    required PluginCubit pluginCubit,
    required SkillCubit skillCubit,
    required McpCubit mcpCubit,
    required ExtensionCubit extensionCubit,
    required ChatCubit chatCubit,
    required SessionRepository sessionRepo,
    required LayoutCubit layoutCubit,
    required bool isSshMode,
    required String? homeSshProfileId,
    required bool Function(String id) sshProfileExists,
    required Future<void> Function() reinstallStorageContext,
    required HomeStorage storage,
    ManagedProviderCubit? managedProviderCubit,
    ManagedProviderUsageCubit? managedProviderUsageCubit,
    RuntimeTarget? home,
    bool reinstallSshHome = true,
    ExpertHubCatalog? expertHubCatalog,
  }) async {
    await bootstrapHomeIndex(
      boot: boot,
      sshProfileCubit: sshProfileCubit,
      teamCubit: teamCubit,
      chatCubit: chatCubit,
      sessionRepo: sessionRepo,
      layoutCubit: layoutCubit,
      isSshMode: isSshMode,
      homeSshProfileId: homeSshProfileId,
      sshProfileExists: sshProfileExists,
      reinstallStorageContext: reinstallStorageContext,
      storage: storage,
      home: home,
      reinstallSshHome: reinstallSshHome,
      expertHubCatalog: expertHubCatalog,
    );
    await warmShellConfig(boot: boot, appProviderCubit: appProviderCubit);
    await warmAuxiliaryData(
      boot: boot,
      llmConfigCubit: llmConfigCubit,
      appProviderCubit: appProviderCubit,
      teamCubit: teamCubit,
      pluginCubit: pluginCubit,
      skillCubit: skillCubit,
      mcpCubit: mcpCubit,
      extensionCubit: extensionCubit,
    );
    await _timed(
      boot,
      'loadWorkspaceData',
      () => chatCubit.loadWorkspaceData(sessionRepo),
    );
    final managedProviders = managedProviderCubit;
    final managedUsage = managedProviderUsageCubit;
    if (managedProviders != null && managedUsage != null) {
      await reloadManagedProviderData(
        boot: boot,
        managedProviderCubit: managedProviders,
        managedProviderUsageCubit: managedUsage,
      );
    }
  }

  static Future<T> _timed<T>(
    BootLog boot,
    String name,
    Future<T> Function() fn,
  ) async {
    final sw = Stopwatch()..start();
    try {
      return await fn();
    } finally {
      appLogger.i('[boot] $name +${sw.elapsedMilliseconds}ms');
    }
  }

  static Future<void> _ensureDefaultWorkspace(
    BootLog boot, {
    required LaunchProfileCubit teamCubit,
    required ChatCubit chatCubit,
    required SessionRepository sessionRepo,
    required HomeStorage storage,
    RuntimeTarget? home,
    ExpertHubCatalog? expertHubCatalog,
  }) async {
    final defaultTeam = teamCubit.state.teams
        .where((t) => t.id == LaunchProfileProvisioner.defaultNativeTeamId)
        .firstOrNull;
    if (defaultTeam == null) return;

    final mutated = await _timed(
      boot,
      'defaultWorkspaceEnsure',
      () => DefaultWorkspaceService.ensureDefault(
        sessionRepo,
        defaultTeam: defaultTeam,
        storage: storage,
        knownWorkspaces: chatCubit.state.workspaces,
        home: home,
        catalog: expertHubCatalog,
      ),
    );
    if (mutated) {
      await _timed(
        boot,
        'loadWorkspaceIndexAfterSeed',
        () => chatCubit.loadWorkspaceIndex(sessionRepo),
      );
    }
  }
}
