import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart'
    show pathContextForDataRoot;
import 'dart:convert';

import '../agent_ports.dart';
import '../capabilities/plugin_manifest_paths.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'cli_plugin_layout.dart';
import 'cli_plugin_provision_cache.dart';
import 'installed_plugin_catalog.dart';

/// Shared Claude-flavor plugin registry writer (installed_plugins v2, enabledPlugins).
///
/// Used by Claude Code, FlashskyAI, and Cursor provisioners.
class ClaudeFlavorRegistryWriter {
  ClaudeFlavorRegistryWriter({
    required this.fs,
    required this.teampilotRoot,
    this.logger = const NoopAgentLogger(),
  });

  final AgentWritableFileSystem fs;
  final String teampilotRoot;
  final AgentLogger logger;

  static const installedPluginsFileName = 'installed_plugins.json';
  static const knownMarketplacesFileName = 'known_marketplaces.json';
  static const localMarketplaceName = 'local';

  Future<void> write({
    required String configDir,
    required String memberPluginsDir,
    required AgentId tool,
    required List<String> enabledIds,
    required PluginManifestPaths paths,
    required List<Plugin> catalog,
    String? memberProvisionJson,
  }) async {
    final pluginsStat = await fs.stat(memberPluginsDir);
    if (!pluginsStat.isDirectory) return;

    final resolvedCatalog = catalog.isEmpty
        ? await _loadInstalledCatalog()
        : catalog;
    final enabledById = {
      for (final p in resolvedCatalog)
        if (enabledIds.isEmpty || enabledIds.contains(p.id)) p.id: p,
    };

    final pluginsDir = fs.pathContext.join(configDir, 'plugins');
    final resolvedMemberProvisionJson =
        memberProvisionJson ??
        await CliPluginProvisionCache.memberProvisionStampJson(
          fs: fs,
          memberPluginsDir: memberPluginsDir,
        );
    final marketplaceSourceStamps = await _marketplaceSourceStampsFromCatalog(
      catalog: resolvedCatalog,
      enabledIds: enabledIds,
    );
    if (await CliPluginProvisionCache.isRegistryCurrent(
      fs: fs,
      pluginsDir: pluginsDir,
      configDir: configDir,
      tool: tool.value,
      paths: paths,
      memberProvisionStampJson: resolvedMemberProvisionJson,
      enabledPluginIds: enabledIds,
      catalog: resolvedCatalog,
      marketplaceSourceStamps: marketplaceSourceStamps,
    )) {
      return;
    }

    final needsMarketplaceCatalog = _needsMarketplaceCatalog(
      catalog: resolvedCatalog,
      enabledIds: enabledIds,
    );
    final marketplaceCtx = needsMarketplaceCatalog
        ? await _MarketplaceLaunchContext.fromCatalog(
            catalog: resolvedCatalog,
            enabledIds: enabledIds,
            fs: fs,
            teampilotRoot: teampilotRoot,
          )
        : _MarketplaceLaunchContext.empty();

    final enabledPlugins = <String, bool>{};
    final installedV2 = <String, List<Map<String, Object?>>>{};
    final localMarketplacePlugins = <Map<String, Object?>>[];
    final marketplaceEntriesCache = <String, List<Map<String, Object?>>>{};

    final entries = await fs.listDir(memberPluginsDir);
    final scanned = await Future.wait(
      entries.map((entry) async {
        if (entry.name.startsWith('.')) return null;
        final bundlePath = fs.pathContext.join(memberPluginsDir, entry.name);
        if (!await CliPluginLayout.isPluginBundleEntry(fs, bundlePath)) {
          return null;
        }
        final root = await CliPluginLayout.resolvePluginRoot(
          fs,
          bundlePath,
          paths: paths,
        );
        if (root == null) return null;

        final manifest = await CliPluginLayout.readManifest(
          fs,
          root,
          paths: paths,
        );
        final pluginName = manifest?.name ?? entry.name;
        final version = manifest?.version ?? '0.0.0';

        final catalogPlugin = _matchCatalogPlugin(
          catalog: resolvedCatalog,
          enabledById: enabledById,
          bundleDirName: entry.name,
          manifestName: pluginName,
        );

        final marketplaceKey =
            catalogPlugin?.marketplaceName ?? localMarketplaceName;
        final cliPluginName = await _resolveCliPluginName(
          pluginsDir: pluginsDir,
          marketplaceKey: marketplaceKey,
          manifestName: pluginName,
          catalogPlugin: catalogPlugin,
          teampilotRoot: teampilotRoot,
          marketplaceEntriesCache: marketplaceEntriesCache,
        );
        final pluginId = '$cliPluginName@$marketplaceKey';
        final localMarketplacePlugin = marketplaceKey == localMarketplaceName
            ? {
                'name': pluginName,
                'source': './$pluginName',
                'version': catalogPlugin?.version ?? version,
              }
            : null;
        return (
          pluginId: pluginId,
          installedEntry: [
            {
              'scope': 'user',
              'installPath': root,
              'version': catalogPlugin?.version ?? version,
              'installedAt': isoNow(),
            },
          ],
          localMarketplacePlugin: localMarketplacePlugin,
        );
      }),
    );

    for (final result in scanned) {
      if (result == null) continue;
      enabledPlugins[result.pluginId] = true;
      installedV2[result.pluginId] = result.installedEntry;
      if (result.localMarketplacePlugin != null) {
        localMarketplacePlugins.add(result.localMarketplacePlugin!);
      }
    }

    if (enabledPlugins.isEmpty) {
      return;
    }

    await fs.ensureDir(pluginsDir);
    await fs.atomicWrite(
      fs.pathContext.join(pluginsDir, installedPluginsFileName),
      const JsonEncoder.withIndent(
        '  ',
      ).convert({'version': 2, 'plugins': installedV2}),
    );

    final materializedMarketplaceStamps = await _writeKnownMarketplaces(
      pluginsDir: pluginsDir,
      paths: paths,
      marketplaceCtx: marketplaceCtx,
      localPlugins: localMarketplacePlugins,
    );

    await _mergeEnabledPluginsIntoSettings(
      configDir: configDir,
      tool: tool.value,
      enabledPlugins: enabledPlugins,
    );

    await CliPluginProvisionCache.writeRegistryStamp(
      fs: fs,
      pluginsDir: pluginsDir,
      configDir: configDir,
      tool: tool.value,
      paths: paths,
      memberProvisionStampJson: resolvedMemberProvisionJson,
      enabledPluginIds: enabledIds,
      catalog: resolvedCatalog,
      marketplaceSourceStamps: materializedMarketplaceStamps,
    );
  }

  Future<List<Plugin>> _loadInstalledCatalog() =>
      InstalledPluginCatalog.load(fs, teampilotRoot);

  /// CLI `enabledPlugins` keys use marketplace catalog names, not bundle manifest names.
  ///
  /// Example: marketplace entry `42crunch-api-security-testing` → git-subdir
  /// `plugins/api-security-testing` whose `plugin.json` name is `api-security-testing`.
  Future<String> _resolveCliPluginName({
    required String pluginsDir,
    required String marketplaceKey,
    required String manifestName,
    required Plugin? catalogPlugin,
    required String teampilotRoot,
    required Map<String, List<Map<String, Object?>>> marketplaceEntriesCache,
  }) async {
    if (marketplaceKey == localMarketplaceName) {
      return catalogPlugin?.name ?? manifestName;
    }

    final fromCatalog = catalogPlugin?.name;
    if (fromCatalog != null && fromCatalog.isNotEmpty) {
      final matched = await _matchMarketplaceEntryName(
        pluginsDir: pluginsDir,
        marketplaceKey: marketplaceKey,
        manifestName: manifestName,
        catalogPlugin: catalogPlugin,
        teampilotRoot: teampilotRoot,
        candidate: fromCatalog,
        marketplaceEntriesCache: marketplaceEntriesCache,
      );
      if (matched != null) return matched;
    }

    final idTail = catalogPlugin?.id.split('/').last;
    if (idTail != null && idTail.isNotEmpty) {
      final matched = await _matchMarketplaceEntryName(
        pluginsDir: pluginsDir,
        marketplaceKey: marketplaceKey,
        manifestName: manifestName,
        catalogPlugin: catalogPlugin,
        teampilotRoot: teampilotRoot,
        candidate: idTail,
        marketplaceEntriesCache: marketplaceEntriesCache,
      );
      if (matched != null) return matched;
    }

    final byManifest = await _matchMarketplaceEntryName(
      pluginsDir: pluginsDir,
      marketplaceKey: marketplaceKey,
      manifestName: manifestName,
      catalogPlugin: catalogPlugin,
      teampilotRoot: teampilotRoot,
      candidate: manifestName,
      marketplaceEntriesCache: marketplaceEntriesCache,
    );
    return byManifest ?? fromCatalog ?? manifestName;
  }

  Future<String?> _matchMarketplaceEntryName({
    required String pluginsDir,
    required String marketplaceKey,
    required String manifestName,
    required Plugin? catalogPlugin,
    required String teampilotRoot,
    required String candidate,
    required Map<String, List<Map<String, Object?>>> marketplaceEntriesCache,
  }) async {
    final entries = await _readMarketplacePluginEntries(
      pluginsDir: pluginsDir,
      marketplaceKey: marketplaceKey,
      catalogPlugin: catalogPlugin,
      teampilotRoot: teampilotRoot,
      marketplaceEntriesCache: marketplaceEntriesCache,
    );
    if (entries.isEmpty) return null;

    for (final entry in entries) {
      final name = entry['name'] as String?;
      if (name != null && name == candidate) return name;
    }

    for (final entry in entries) {
      final name = entry['name'] as String?;
      if (name == null || name.isEmpty) continue;
      if (_entryMatchesManifest(entry, manifestName)) return name;
    }

    return null;
  }

  bool _entryMatchesManifest(Map<String, Object?> entry, String manifestName) {
    final source = entry['source'];
    if (source is String) {
      return source.contains(manifestName);
    }
    if (source is Map) {
      final path = source['path'] as String?;
      if (path != null && path.contains(manifestName)) return true;
      final url = source['url'] as String?;
      if (url != null && url.contains(manifestName)) return true;
    }
    return false;
  }

  Future<List<Map<String, Object?>>> _readMarketplacePluginEntries({
    required String pluginsDir,
    required String marketplaceKey,
    required Plugin? catalogPlugin,
    required String teampilotRoot,
    Map<String, List<Map<String, Object?>>>? marketplaceEntriesCache,
  }) async {
    final cache = marketplaceEntriesCache;
    if (cache != null && cache.containsKey(marketplaceKey)) {
      return cache[marketplaceKey]!;
    }

    final candidates = <String>[
      fs.pathContext.join(
        pluginsDir,
        'marketplaces',
        marketplaceKey,
        claudePluginManifestPaths.manifestDirName,
        'marketplace.json',
      ),
      fs.pathContext.join(
        pluginsDir,
        'marketplaces',
        marketplaceKey,
        flashskyaiPluginManifestPaths.manifestDirName,
        'marketplace.json',
      ),
    ];
    final owner = catalogPlugin?.marketplaceOwner;
    final branch = catalogPlugin?.marketplaceBranch ?? 'main';
    if (owner != null && owner.isNotEmpty) {
      candidates.add(
        fs.pathContext.join(
          pathContextForDataRoot(
            teampilotRoot,
          ).join(teampilotRoot, 'plugins', 'marketplace-cache'),
          owner,
          '$marketplaceKey@$branch',
          claudePluginManifestPaths.manifestDirName,
          'marketplace.json',
        ),
      );
    }

    for (final path in candidates) {
      final text = await fs.readString(path);
      if (text == null || text.trim().isEmpty) continue;
      try {
        final root = (jsonDecode(text) as Map).cast<String, Object?>();
        final entries = (root['plugins'] as List? ?? const [])
            .whereType<Map>()
            .map((m) => m.cast<String, Object?>())
            .toList();
        cache?[marketplaceKey] = entries;
        return entries;
      } catch (_) {
        continue;
      }
    }
    cache?[marketplaceKey] = const [];
    return const [];
  }

  Plugin? _matchCatalogPlugin({
    required List<Plugin> catalog,
    required Map<String, Plugin> enabledById,
    required String bundleDirName,
    required String manifestName,
  }) {
    for (final plugin in enabledById.values) {
      if (plugin.name == manifestName) return plugin;
    }
    for (final plugin in enabledById.values) {
      if (plugin.directory == bundleDirName) return plugin;
    }
    return null;
  }

  Future<List<Map<String, Object?>>> _writeKnownMarketplaces({
    required String pluginsDir,
    required PluginManifestPaths paths,
    required _MarketplaceLaunchContext marketplaceCtx,
    required List<Map<String, Object?>> localPlugins,
  }) async {
    final now = isoNow();
    final known = <String, Map<String, Object?>>{};
    final sourceStamps = <Map<String, Object?>>[];

    final marketplaceResults = await Future.wait(
      marketplaceCtx.enabledMarketplaces.map((entry) async {
        final name = entry.name;
        final teampilotCache = entry.cacheDir;
        final cacheStat = await fs.stat(teampilotCache);
        if (!cacheStat.isDirectory) return null;

        final stamp =
            await CliPluginProvisionCache.marketplaceSourceStampFromCacheDir(
              fs: fs,
              name: name,
              cacheDir: teampilotCache,
            ) ??
            CliPluginProvisionCache.marketplaceSourceStampEntry(
              name: name,
              teampilotCacheDir: teampilotCache,
              sourceMtimeMs: cacheStat.mtime?.millisecondsSinceEpoch ?? 0,
            );

        final cliInstallLocation = await _materializeMarketplaceForCli(
          pluginsDir: pluginsDir,
          marketplaceName: name,
          teampilotCacheDir: teampilotCache,
          paths: paths,
        );
        if (cliInstallLocation == null) {
          return (stamp: stamp, knownEntry: null);
        }

        return (
          stamp: stamp,
          knownEntry: MapEntry(name, {
            'source': {'source': 'github', 'repo': entry.repo},
            'installLocation': cliInstallLocation,
            'lastUpdated': now,
          }),
        );
      }),
    );

    for (final result in marketplaceResults) {
      if (result == null) continue;
      sourceStamps.add(result.stamp);
      if (result.knownEntry != null) {
        known[result.knownEntry!.key] = result.knownEntry!.value;
      }
    }

    if (localPlugins.isNotEmpty) {
      final localInstallLocation = await _writeLocalMarketplaceStub(
        pluginsDir: pluginsDir,
        paths: paths,
        plugins: localPlugins,
      );
      known[localMarketplaceName] = {
        'source': {'source': 'directory', 'path': localInstallLocation},
        'installLocation': localInstallLocation,
        'lastUpdated': now,
      };
    }

    if (known.isEmpty) return sourceStamps;

    await fs.atomicWrite(
      fs.pathContext.join(pluginsDir, knownMarketplacesFileName),
      const JsonEncoder.withIndent('  ').convert(known),
    );
    return sourceStamps;
  }

  static bool _needsMarketplaceCatalog({
    required List<Plugin> catalog,
    required List<String> enabledIds,
  }) {
    final enabled = enabledIds.isEmpty
        ? catalog
        : catalog.where((p) => enabledIds.contains(p.id));
    return enabled.any(
      (p) => p.marketplaceName != null && p.marketplaceName!.trim().isNotEmpty,
    );
  }

  Future<List<Map<String, Object?>>> _marketplaceSourceStampsFromCatalog({
    required List<Plugin> catalog,
    required List<String> enabledIds,
  }) async {
    final enabled = enabledIds.isEmpty
        ? catalog
        : catalog.where((p) => enabledIds.contains(p.id));
    final seen = <String>{};
    final stamps = <Map<String, Object?>>[];

    for (final plugin in enabled) {
      final name = plugin.marketplaceName?.trim();
      final owner = plugin.marketplaceOwner?.trim();
      if (name == null || name.isEmpty || owner == null || owner.isEmpty) {
        continue;
      }
      if (!seen.add(name)) continue;

      final branch = plugin.marketplaceBranch?.trim().isNotEmpty == true
          ? plugin.marketplaceBranch!.trim()
          : 'main';
      final cacheDir = fs.pathContext.join(
        pathContextForDataRoot(
          teampilotRoot,
        ).join(teampilotRoot, 'plugins', 'marketplace-cache'),
        owner,
        '$name@$branch',
      );
      final stamp =
          await CliPluginProvisionCache.marketplaceSourceStampFromCacheDir(
            fs: fs,
            name: name,
            cacheDir: cacheDir,
          );
      if (stamp != null) stamps.add(stamp);
    }

    return stamps;
  }

  /// Links TeamPilot's git cache into `{CONFIG_DIR}/plugins/marketplaces/<name>/`.
  ///
  /// Symlink preferred; copy fallback when symlinks are unavailable. Claude Code
  /// expects marketplace data under the session plugins tree, not under
  /// `plugins/marketplace-cache`. FlashskyAI additionally needs
  /// `.flashskyai-plugin/marketplace.json` beside `.claude-plugin/`.
  Future<String?> _materializeMarketplaceForCli({
    required String pluginsDir,
    required String marketplaceName,
    required String teampilotCacheDir,
    required PluginManifestPaths paths,
  }) async {
    final ctx = fs.pathContext;
    final dest = ctx.join(pluginsDir, 'marketplaces', marketplaceName);
    // A pre-seeded symlink already shares the per-tool flavor dir (created by
    // MarketplaceSharedStore): keep it instead of reverting to a full copy.
    // Never write a stamp through the link into the shared dir.
    // Project onto the *target* path. Writing through [dest] records
    // EnsureDir/copyTree under the session link; on SSH that link is dangling
    // (flavor is a provided-link) and GNU mkdir -p fails with File exists.
    final destStat = await agentLstat(fs, dest);
    if (_isSymlinkStat(destStat)) {
      final target = await fs.readSymlinkTarget(dest);
      if (target != null) {
        final resolved = ctx.normalize(
          ctx.isAbsolute(target) ? target : ctx.join(ctx.dirname(dest), target),
        );
        await CliPluginLayout.projectBundleToFlavor(fs, resolved, paths);
      }
      return dest;
    }
    if (await CliPluginProvisionCache.isMarketplaceMaterializationCurrent(
      fs: fs,
      dest: dest,
      teampilotCacheDir: teampilotCacheDir,
    )) {
      await CliPluginLayout.projectBundleToFlavor(fs, dest, paths);
      logger.debug(
        '[CliPluginRegistry] materializeMarketplace: skipped copy ($marketplaceName)',
      );
      return dest;
    }

    var linked = await CliPluginLayout.linkOrCopyTree(
      fs: fs,
      source: teampilotCacheDir,
      destination: dest,
    );
    // Flavor projection needs a materialized tree (symlink targets skip sibling writes).
    if (linked) {
      await fs.removeRecursive(dest);
      linked = false;
      await fs.copyTree(source: teampilotCacheDir, destination: dest);
    }
    await CliPluginLayout.projectBundleToFlavor(fs, dest, paths);
    final manifestPath = ctx.join(
      dest,
      claudePluginManifestPaths.manifestDirName,
      'marketplace.json',
    );
    if (!(await fs.stat(manifestPath)).isFile) {
      await fs.removeRecursive(dest);
      return null;
    }
    await CliPluginProvisionCache.writeMarketplaceSourceStamp(
      fs: fs,
      dest: dest,
      teampilotCacheDir: teampilotCacheDir,
    );
    return dest;
  }

  Future<String> _writeLocalMarketplaceStub({
    required String pluginsDir,
    required PluginManifestPaths paths,
    required List<Map<String, Object?>> plugins,
  }) async {
    final manifestDir = paths.manifestDirName;
    final stubRoot = fs.pathContext.join(
      pluginsDir,
      'marketplaces',
      localMarketplaceName,
    );
    final manifestPath = fs.pathContext.join(
      stubRoot,
      manifestDir,
      'marketplace.json',
    );
    await fs.ensureDir(fs.pathContext.dirname(manifestPath));
    if (!(await fs.stat(manifestPath)).isFile) {
      await fs.atomicWrite(
        manifestPath,
        const JsonEncoder.withIndent('  ').convert({
          'name': localMarketplaceName,
          'owner': {'name': 'TeamPilot'},
          'plugins': plugins,
        }),
      );
      await CliPluginLayout.projectBundleToFlavor(fs, stubRoot, paths);
    }
    return stubRoot;
  }

  Future<void> _mergeEnabledPluginsIntoSettings({
    required String configDir,
    required String tool,
    required Map<String, bool> enabledPlugins,
  }) async {
    const settingsFileName = 'settings.json';
    final settingsPath = fs.pathContext.join(configDir, settingsFileName);
    Map<String, Object?> settings = {};
    final existing = await fs.readString(settingsPath);
    if (existing != null && existing.trim().isNotEmpty) {
      try {
        settings = (jsonDecode(existing) as Map).cast<String, Object?>();
      } catch (_) {
        settings = {};
      }
    }

    final merged = Map<String, Object?>.from(
      (settings['enabledPlugins'] as Map?)?.cast<String, Object?>() ?? const {},
    );
    merged.addAll(enabledPlugins);
    settings['enabledPlugins'] = merged;

    await fs.atomicWrite(
      settingsPath,
      const JsonEncoder.withIndent('  ').convert(settings),
    );
  }

  static String isoNow() => DateTime.now().toUtc().toIso8601String();
}

class _EnabledMarketplaceEntry {
  const _EnabledMarketplaceEntry({
    required this.name,
    required this.repo,
    required this.cacheDir,
  });

  final String name;

  /// GitHub `owner/name` the marketplace ships from. Claude Code requires a
  /// GitHub source for reserved marketplace names (e.g. `claude-plugins-official`),
  /// so `known_marketplaces.json` must record the repo, not a directory path.
  final String repo;
  final String cacheDir;
}

class _MarketplaceLaunchContext {
  _MarketplaceLaunchContext({
    required this.sourceStamps,
    required this.enabledMarketplaces,
  });

  final List<Map<String, Object?>> sourceStamps;
  final List<_EnabledMarketplaceEntry> enabledMarketplaces;

  static _MarketplaceLaunchContext empty() => _MarketplaceLaunchContext(
    sourceStamps: const [],
    enabledMarketplaces: const [],
  );

  static Future<_MarketplaceLaunchContext> fromCatalog({
    required List<Plugin> catalog,
    required List<String> enabledIds,
    required AgentWritableFileSystem fs,
    required String teampilotRoot,
  }) async {
    final enabled = enabledIds.isEmpty
        ? catalog
        : catalog.where((p) => enabledIds.contains(p.id));
    final stamps = <Map<String, Object?>>[];
    final enabledEntries = <_EnabledMarketplaceEntry>[];
    final seen = <String>{};

    for (final plugin in enabled) {
      final name = plugin.marketplaceName?.trim();
      final owner = plugin.marketplaceOwner?.trim();
      if (name == null || name.isEmpty || owner == null || owner.isEmpty) {
        continue;
      }
      if (!seen.add(name)) continue;

      final branch = plugin.marketplaceBranch?.trim().isNotEmpty == true
          ? plugin.marketplaceBranch!.trim()
          : 'main';
      final teampilotCache = fs.pathContext.join(
        pathContextForDataRoot(
          teampilotRoot,
        ).join(teampilotRoot, 'plugins', 'marketplace-cache'),
        owner,
        '$name@$branch',
      );
      final cacheStat = await fs.stat(teampilotCache);
      if (!cacheStat.isDirectory) continue;

      final stamp =
          await CliPluginProvisionCache.marketplaceSourceStampFromCacheDir(
            fs: fs,
            name: name,
            cacheDir: teampilotCache,
          );
      if (stamp == null) continue;
      stamps.add(stamp);
      enabledEntries.add(
        _EnabledMarketplaceEntry(
          name: name,
          repo: '$owner/$name',
          cacheDir: teampilotCache,
        ),
      );
    }

    return _MarketplaceLaunchContext(
      sourceStamps: stamps,
      enabledMarketplaces: enabledEntries,
    );
  }
}

bool _isSymlinkStat(AgentFileStat stat) {
  if (stat is AgentSymlinkStat) return stat.isSymlink;
  try {
    return (stat as dynamic).isSymlink as bool;
  } on Object {
    return false;
  }
}
