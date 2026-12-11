import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AgentAppPaths;
import 'package:teampilot_common/teampilot_common.dart' as common;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Pure path math over a TeamPilot app-data root — no runtime binding.
@immutable
class AppPaths implements AgentAppPaths {
  const AppPaths(this.basePath);

  @override
  final String basePath;

  p.Context get _ctx => pathContextForDataRoot(basePath);

  String get launchProfilesDir => _ctx.join(basePath, 'launch-profiles');

  String get extensionsStateJson =>
      _ctx.join(basePath, 'extensions', 'state.json');

  String get notificationsJson => notificationsJsonForTeampilotRoot(basePath);

  String get eventTransportJson => eventTransportJsonForTeampilotRoot(basePath);

  String get sessionProtocolJson =>
      sessionProtocolJsonForTeampilotRoot(basePath);

  String attentionLogJsonForEpoch(int epoch) =>
      attentionLogJsonForEpochAtTeampilotRoot(basePath, epoch);

  static String attentionLogJsonForEpochAtTeampilotRoot(
    String teampilotRoot,
    int epoch,
  ) => _pathUnderTeampilotRoot(teampilotRoot, 'attention/log-$epoch.jsonl');

  String get attentionCursorsJson =>
      attentionCursorsJsonForTeampilotRoot(basePath);

  static String attentionCursorsJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'attention/cursors.json');

  String get cliPresetsJson => _ctx.join(basePath, 'cli-presets.json');

  /// Linux desktop / `path_provider` app-data id (e.g. `~/.local/share/com.hhoa.teampilot`).
  static const teampilotAppDataDirName = 'com.hhoa.teampilot';

  /// Default TeamPilot UI data root for a remote POSIX home (matches [basePath] on desktop).
  static String defaultTeampilotAppDataDirForHome(String home) =>
      pathContextForDataRoot(
        home,
      ).join(home, '.local', 'share', teampilotAppDataDirName);

  static p.Context get posixPathContext => common.posixPathContext;

  /// POSIX-style roots (remote SSH paths, in-memory `/tp` tests) must not use
  /// the host [p.context] on Windows — otherwise joins emit `\` separators.
  static p.Context pathContextForDataRoot(String root) =>
      common.pathContextForDataRoot(root);

  /// Parent of `skills/installed` or `plugins/installed`.
  static String teampilotRootFromInstalledScopeDir(String installedScopeDir) {
    final ctx = pathContextForDataRoot(installedScopeDir);
    if (ctx.basename(installedScopeDir) != 'installed') {
      throw ArgumentError.value(
        installedScopeDir,
        'installedScopeDir',
        'must be a skills/installed or plugins/installed directory',
      );
    }
    return ctx.dirname(ctx.dirname(installedScopeDir));
  }

  /// Joins under [root], using POSIX separators when [root] is a remote path.
  ///
  /// [segment] is written POSIX-style (`a/b/c`) so it stays identical across
  /// hosts; split it and re-join with the host context so Windows roots never
  /// end up with mixed `\`/`/` separators (`...\plugins/marketplace-cache`).
  static String _pathUnderTeampilotRoot(String teampilotRoot, String segment) {
    final parts = segment.split('/');
    if (teampilotRoot.startsWith('/')) {
      return posixPathContext.joinAll([teampilotRoot, ...parts]);
    }
    return p.joinAll([teampilotRoot, ...parts]);
  }

  /// UI identity JSON under a TeamPilot app-data root ([launchProfilesDir] layout).
  static String launchProfilesDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'launch-profiles');

  /// Installed skill packages (`manifest.json` + per-skill dirs).
  static String skillsDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'skills/installed');

  static String skillBackupsDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'skills/backups');

  static String workspaceDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'workspace');

  static String cliDefaultsDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'cli-defaults');

  /// Skill marketplace repo list.
  static String skillReposConfigPathForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'skills/repos.json');

  /// Skill registry sources (skills/registries.json).
  static String skillRegistriesConfigPathForTeampilotRoot(
    String teampilotRoot,
  ) => _pathUnderTeampilotRoot(teampilotRoot, 'skills/registries.json');

  /// Local disk cache for GitHub skill repos (tarball files + discovered skills).
  static String skillRepoCacheDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'skills/repo-cache');

  /// Installed skill pack runtimes (bin links + install.json exports).
  static String skillPacksInstallDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'skills/packs');

  static String skillPackCatalogCacheDirForTeampilotRoot(
    String teampilotRoot,
  ) => _pathUnderTeampilotRoot(teampilotRoot, 'skill-packs/cache');

  /// Installed plugin bundles.
  static String pluginsDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'plugins/installed');

  static String pluginBackupsDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'plugins/backups');

  static String pluginsJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'plugins/plugins.json');

  static String extensionsStateJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'extensions/state.json');

  static String notificationsJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'notifications.json');

  static String eventTransportJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'event-transport.json');

  static String sessionProtocolJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'session-protocol.json');

  static String managedProviderDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'providers/managed');

  static String managedProviderConfigFileForTeampilotRoot(
    String teampilotRoot,
  ) => _pathUnderTeampilotRoot(
    teampilotRoot,
    'providers/managed/providers.json',
  );

  static String managedProviderUsageCacheFileForTeampilotRoot(
    String teampilotRoot,
  ) => _pathUnderTeampilotRoot(
    teampilotRoot,
    'providers/managed/usage-cache.json',
  );

  static String pluginMarketplacesConfigPathForTeampilotRoot(
    String teampilotRoot,
  ) => _pathUnderTeampilotRoot(teampilotRoot, 'plugins/marketplaces.json');

  static String pluginMarketplaceCacheDirForTeampilotRoot(
    String teampilotRoot,
  ) => _pathUnderTeampilotRoot(teampilotRoot, 'plugins/marketplace-cache');

  static String pluginExternalCacheDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'plugins/external-cache');

  /// Global MCP server catalog (`mcp/mcp_servers.json`).
  static String mcpServersJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'mcp/mcp_servers.json');

  static String mcpRegistrySourcesConfigPathForTeampilotRoot(
    String teampilotRoot,
  ) => _pathUnderTeampilotRoot(teampilotRoot, 'mcp/registry_sources.json');

  static String mcpBackupsDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'mcp/backups');

  /// Cached MCP discovery listings from remote catalogs (Smithery / official).
  static String mcpDiscoveryCacheDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'mcp/discovery-cache');

  /// Cached ACP agent registry (`registry.json` + fetch timestamp).
  static String acpRegistryCacheDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'acp/registry-cache');

  static String teamHubDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'team-hub');

  static String teamHubCacheDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'team-hub/cache');

  static String teamHubRegistriesJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'team-hub/registries.json');

  static String teamHubFavoritesJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'team-hub/favorites.json');

  static String teamHubRecentJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'team-hub/recent.json');

  static String memberHubDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'member-hub');

  static String memberHubFavoritesJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'member-hub/favorites.json');

  static String memberHubRecentJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'member-hub/recent.json');

  static String memberHubLocalTemplatesDirForTeampilotRoot(
    String teampilotRoot,
  ) => _pathUnderTeampilotRoot(teampilotRoot, 'member-hub/local-templates');

  static String memberHubCacheDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'member-hub/cache');

  static String hubPublishDirForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'hub-publish');

  static String hubPublishRecordsJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'hub-publish/records.json');

  static String homeWorkspaceWorkspaceFavoritesJsonForTeampilotRoot(
    String teampilotRoot,
  ) => _pathUnderTeampilotRoot(teampilotRoot, 'ui/workspace-favorites.json');

  static String homeWorkspaceWorkspaceDisplayPrefsJsonForTeampilotRoot(
    String teampilotRoot,
  ) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'ui/workspace-display-prefs.json');

  static String homeWorkspaceWorkspaceLaunchPrefsJsonForTeampilotRoot(
    String teampilotRoot,
  ) => _pathUnderTeampilotRoot(teampilotRoot, 'ui/workspace-launch-prefs.json');

  static String homeWorkspaceRecentWorkspacesJsonForTeampilotRoot(
    String teampilotRoot,
  ) => _pathUnderTeampilotRoot(teampilotRoot, 'ui/recent-workspaces.json');

  static String homeWorkspaceClosedWorkspacesJsonForTeampilotRoot(
    String teampilotRoot,
  ) => _pathUnderTeampilotRoot(teampilotRoot, 'ui/closed-workspaces.json');

  static String homeWorkspaceOpenWorkspacesJsonForTeampilotRoot(
    String teampilotRoot,
  ) => _pathUnderTeampilotRoot(teampilotRoot, 'ui/open-workspace-tabs.json');

  static String teamGenerationSettingsJsonForTeampilotRoot(
    String teampilotRoot,
  ) => _pathUnderTeampilotRoot(
    teampilotRoot,
    'ui/team-generation-settings.json',
  );

  static String storageMaintenanceJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'ui/storage-maintenance.json');

  static String storageScanCursorsJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'ui/storage-scan-cursors.json');

  String get skillRepoCacheDir => skillRepoCacheDirForTeampilotRoot(basePath);

  String get skillPacksInstallDir =>
      skillPacksInstallDirForTeampilotRoot(basePath);

  String get skillPackCatalogCacheDir =>
      skillPackCatalogCacheDirForTeampilotRoot(basePath);

  String get pluginMarketplaceCacheDir =>
      pluginMarketplaceCacheDirForTeampilotRoot(basePath);

  String get pluginExternalCacheDir =>
      pluginExternalCacheDirForTeampilotRoot(basePath);

  String get pluginsJson => pluginsJsonForTeampilotRoot(basePath);
  String get mcpServersJson => mcpServersJsonForTeampilotRoot(basePath);

  String get mcpRegistrySourcesConfigPath =>
      mcpRegistrySourcesConfigPathForTeampilotRoot(basePath);
  String get mcpBackupsDir => mcpBackupsDirForTeampilotRoot(basePath);
  String get mcpDiscoveryCacheDir =>
      mcpDiscoveryCacheDirForTeampilotRoot(basePath);
  String get acpRegistryCacheDir =>
      acpRegistryCacheDirForTeampilotRoot(basePath);
  String get pluginMarketplacesConfigPath =>
      pluginMarketplacesConfigPathForTeampilotRoot(basePath);

  /// Workbench entities: `workspace/workspaces/{id}/manifest.json`, sessions, bus.
  String get workspaceDir => _ctx.join(basePath, 'workspace');

  /// App-wide CLI default trees (`cli-defaults/{tool}/`).
  String get cliDefaultsDir => _ctx.join(basePath, 'cli-defaults');

  String get skillReposConfigPath =>
      skillReposConfigPathForTeampilotRoot(basePath);

  String get skillRegistriesConfigPath =>
      skillRegistriesConfigPathForTeampilotRoot(basePath);

  String get teamHubDir => teamHubDirForTeampilotRoot(basePath);
  String get teamHubCacheDir => teamHubCacheDirForTeampilotRoot(basePath);
  String get teamHubRegistriesJson =>
      teamHubRegistriesJsonForTeampilotRoot(basePath);
  String get teamHubFavoritesJson =>
      teamHubFavoritesJsonForTeampilotRoot(basePath);
  String get teamHubRecentJson => teamHubRecentJsonForTeampilotRoot(basePath);

  String get memberHubDir => memberHubDirForTeampilotRoot(basePath);
  String get memberHubFavoritesJson =>
      memberHubFavoritesJsonForTeampilotRoot(basePath);
  String get memberHubRecentJson =>
      memberHubRecentJsonForTeampilotRoot(basePath);
  String get memberHubLocalTemplatesDir =>
      memberHubLocalTemplatesDirForTeampilotRoot(basePath);
  String get memberHubCacheDir => memberHubCacheDirForTeampilotRoot(basePath);
  String get hubPublishDir => hubPublishDirForTeampilotRoot(basePath);
  String get hubPublishRecordsJson =>
      hubPublishRecordsJsonForTeampilotRoot(basePath);

  String get homeWorkspaceWorkspaceFavoritesJson =>
      homeWorkspaceWorkspaceFavoritesJsonForTeampilotRoot(basePath);

  String get homeWorkspaceWorkspaceDisplayPrefsJson =>
      homeWorkspaceWorkspaceDisplayPrefsJsonForTeampilotRoot(basePath);

  String get homeWorkspaceWorkspaceLaunchPrefsJson =>
      homeWorkspaceWorkspaceLaunchPrefsJsonForTeampilotRoot(basePath);

  String get homeWorkspaceRecentWorkspacesJson =>
      homeWorkspaceRecentWorkspacesJsonForTeampilotRoot(basePath);

  String get homeWorkspaceClosedWorkspacesJson =>
      homeWorkspaceClosedWorkspacesJsonForTeampilotRoot(basePath);

  String get homeWorkspaceOpenWorkspacesJson =>
      homeWorkspaceOpenWorkspacesJsonForTeampilotRoot(basePath);

  String get teamGenerationSettingsJson =>
      teamGenerationSettingsJsonForTeampilotRoot(basePath);

  String get storageMaintenanceJson =>
      storageMaintenanceJsonForTeampilotRoot(basePath);

  String get storageScanCursorsJson =>
      storageScanCursorsJsonForTeampilotRoot(basePath);

  static String worktreeUiPrefsJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'ui/worktree-ui-prefs.json');

  String get worktreeUiPrefsJson =>
      worktreeUiPrefsJsonForTeampilotRoot(basePath);

  static String runUiPrefsJsonForTeampilotRoot(String teampilotRoot) =>
      _pathUnderTeampilotRoot(teampilotRoot, 'ui/run-ui-prefs.json');

  String get runUiPrefsJson => runUiPrefsJsonForTeampilotRoot(basePath);

  /// Application-level unified provider catalog (`providers/providers.json`).
  String get providerConfigDir => _ctx.join(basePath, 'providers');

  String get providerConfigFile =>
      _ctx.join(providerConfigDir, 'providers.json');

  String get managedProviderDir => managedProviderDirForTeampilotRoot(basePath);

  String get managedProviderConfigFile =>
      managedProviderConfigFileForTeampilotRoot(basePath);

  String get managedProviderUsageCacheFile =>
      managedProviderUsageCacheFileForTeampilotRoot(basePath);

  /// Agent CLI token usage, stored on the current home plane.
  String get usageDir => _ctx.join(basePath, 'usage');

  String get usageEventsFile => _ctx.join(usageDir, 'events.jsonl');

  String get usageCursorsFile => _ctx.join(usageDir, 'cursors.json');

  String get usagePricingFile => _ctx.join(usageDir, 'pricing.json');

  String get usageSyncStateFile => _ctx.join(usageDir, 'sync_state.json');

  /// Account-level Cursor dashboard import. Kept apart from the per-session
  /// scanner so a later sync can replace its own window.
  String get usageCursorImportFile => _ctx.join(usageDir, 'cursor_import.json');

  /// Account-level Cursor usage: account catalog, UI state, per-account cache.
  String get cursorUsageDir => _ctx.join(basePath, 'cursor_usage');

  String get cursorUsageAccountsFile =>
      _ctx.join(cursorUsageDir, 'accounts.json');

  String cursorUsageCacheFile(String accountId) =>
      _ctx.join(cursorUsageDir, 'cache', '$accountId.json');

  String get sshProfilesDir => _ctx.join(basePath, 'ssh_profiles');

  String get vaultDir => _ctx.join(basePath, 'vault');
  String get vaultFile => _ctx.join(vaultDir, 'vault.json');
  String get vaultBackupFile => _ctx.join(vaultDir, 'vault.json.bak');

  /// Control-plane runtime targets registry (`targets.json`). Holds the
  /// authoritative `defaultTargetId`, persisted ssh targets, and WSL distro.
  String get targetsFile => _ctx.join(basePath, 'targets.json');

  String providerToolDir(String tool, String providerId) =>
      _ctx.join(providerConfigDir, tool.trim(), providerId.trim());
}

/// Resolves the platform Documents directory for default workspace [primaryPath].
class DefaultWorkspaceDirectory {
  DefaultWorkspaceDirectory._();

  // Versioned so the v1 cache (hard-coded `~/Documents` on Linux, which ignored
  // the XDG user-dirs config) is dropped and re-resolved against the real
  // documents dir. This key is only an auto-cache; no settings UI writes it.
  static const _prefsKey = 'teampilot.default_documents_directory_path.v2';

  static String? _cachedPath;

  /// Resolves the OS Documents folder used as the default workspace parent.
  ///
  /// On cold start, [getApplicationDocumentsDirectory] can take ~1–2s on Linux
  /// (portal/DBus). We prefer a persisted path, then a platform fast path, and
  /// only fall back to path_provider when needed.
  static Future<String> resolve({SharedPreferences? preferences}) async {
    final cached = _cachedPath;
    if (cached != null && cached.isNotEmpty) return cached;

    final prefs = preferences;
    if (prefs != null) {
      final persisted = prefs.getString(_prefsKey)?.trim();
      if (persisted != null &&
          persisted.isNotEmpty &&
          _directoryExists(persisted)) {
        _cachedPath = persisted;
        return persisted;
      }
    }

    final fast = _platformDocumentsFastPath();
    if (fast != null && _directoryExists(fast)) {
      await Directory(fast).create(recursive: true);
      _cachedPath = fast;
      await prefs?.setString(_prefsKey, fast);
      return fast;
    }

    final dir = await getApplicationDocumentsDirectory();
    await Directory(dir.path).create(recursive: true);
    _cachedPath = dir.path;
    await prefs?.setString(_prefsKey, dir.path);
    return dir.path;
  }

  static bool _directoryExists(String path) {
    try {
      return Directory(path).existsSync();
    } on Object {
      return false;
    }
  }

  @visibleForTesting
  static String? platformDocumentsFastPathForTesting() =>
      _platformDocumentsFastPath();

  static String? _platformDocumentsFastPath() {
    if (Platform.isLinux) return _linuxDocumentsFastPath();
    if (Platform.isMacOS) {
      final home = Platform.environment['HOME']?.trim();
      if (home != null && home.isNotEmpty) return p.join(home, 'Documents');
      return null;
    }
    if (Platform.isWindows) {
      final userProfile = Platform.environment['USERPROFILE']?.trim();
      if (userProfile != null && userProfile.isNotEmpty) {
        return p.join(userProfile, 'Documents');
      }
    }
    return null;
  }

  /// Linux documents dir without touching the ~1–2s portal/DBus path.
  ///
  /// Prefers the exported [XDG_DOCUMENTS_DIR], then the persisted
  /// `~/.config/user-dirs.dirs` entry, and only then falls back to the English
  /// `~/Documents` default. Hardcoding `~/Documents` ignored the common case
  /// where xdg-user-dirs is configured to a different name (e.g. `~/Document`).
  static String? _linuxDocumentsFastPath() {
    final env = Platform.environment['XDG_DOCUMENTS_DIR']?.trim();
    if (env != null && env.isNotEmpty) return env;

    final home = Platform.environment['HOME']?.trim();
    if (home == null || home.isEmpty) return null;

    final configured = _readXdgDocumentsDir(home);
    if (configured != null && configured.isNotEmpty) return configured;

    return p.join(home, 'Documents');
  }

  static String? _readXdgDocumentsDir(String home) {
    try {
      final file = File(p.join(home, '.config', 'user-dirs.dirs'));
      if (!file.existsSync()) return null;
      return parseXdgDocumentsDir(file.readAsStringSync(), home: home);
    } on Object {
      return null;
    }
  }

  /// Parses `XDG_DOCUMENTS_DIR=...` out of a `user-dirs.dirs` body.
  ///
  /// Values are shell-escaped (`"$HOME/Document"` or `"/data/docs"`); only
  /// `$HOME` is expanded, matching the xdg-user-dirs format.
  @visibleForTesting
  static String? parseXdgDocumentsDir(String contents, {required String home}) {
    const key = 'XDG_DOCUMENTS_DIR=';
    for (final rawLine in contents.split('\n')) {
      final line = rawLine.trim();
      if (!line.startsWith(key)) continue;
      var value = line.substring(key.length).trim();
      if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
        value = value.substring(1, value.length - 1);
      }
      value = value.replaceAll(r'$HOME', home).trim();
      return value.isEmpty ? null : value;
    }
    return null;
  }

  /// `<Documents>/TeamPilot`: the single TeamPilot-owned subtree under the OS
  /// documents folder (never the documents root itself).
  static String teamPilotDirFromDocuments(String documentsDir) {
    final ctx = AppPaths.pathContextForDataRoot(documentsDir);
    return ctx.join(documentsDir, 'TeamPilot');
  }

  /// Working directory of the built-in personal workspace: `<Documents>/TeamPilot`.
  /// Created on first access so the seeded default workspace always has a real dir.
  static Future<String> resolveDefaultWorkspacePath() async {
    final path = teamPilotDirFromDocuments(await resolve());
    await Directory(path).create(recursive: true);
    return path;
  }

  /// Shared landing compose import folder: `<Documents>/TeamPilot/Attachments`.
  static Future<String> resolveTeamPilotAttachmentsPath() async {
    final path = p.join(await resolveDefaultWorkspacePath(), 'Attachments');
    await Directory(path).create(recursive: true);
    return path;
  }

  @visibleForTesting
  static void setForTesting(String path) {
    _cachedPath = path;
  }

  @visibleForTesting
  static void resetForTesting() {
    _cachedPath = null;
  }
}

class AppPathsBootstrapper {
  AppPathsBootstrapper._();

  static AppPaths? _current;

  static bool get isInitialized => _current != null;

  static AppPaths get current {
    final paths = _current;
    if (paths == null || paths.basePath.isEmpty) {
      throw StateError(
        'AppPathsBootstrapper.init() must be called before using application data paths.',
      );
    }
    return paths;
  }

  static Future<void> init() async {
    final dir = await getApplicationSupportDirectory();
    syncPaths(AppPaths(dir.path));
  }

  static void syncPaths(AppPaths paths) {
    _current = paths;
  }

  @visibleForTesting
  static void setCurrentForTesting(AppPaths paths) {
    syncPaths(paths);
  }

  @visibleForTesting
  static void resetForTesting() {
    _current = null;
  }
}
