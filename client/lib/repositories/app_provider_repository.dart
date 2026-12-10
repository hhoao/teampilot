import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'dart:convert';

import 'package:teampilot_common/agent_id.dart';

import '../utils/logging/logger.dart';

import '../services/io/filesystem.dart';
import '../services/storage/home_storage.dart';

export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AppProviderRepositoryException;

/// Returns the linked managed entry's secret value, or null when the entry
/// or its secret is missing. Injected by the app shell.
typedef LinkedCredentialLookup =
    Future<String?> Function(String managedProviderId);

class AppProviderRepository implements AppProviderCatalog {
  AppProviderRepository({
    String? basePath,
    ToolConfigGenerator? generator,
    Filesystem? fs,
    required HomeStorage storage,
    required ProviderPersistenceStrategyResolver persistenceResolver,
    required LinkedCredentialLookup? linkedCredentialLookup,
  }) : _basePathOverride = basePath,
       _generator = generator ?? const ToolConfigGenerator(),
       _fsOverride = fs,
       _storage = storage,
       _persistenceResolver = persistenceResolver,
       _linkedCredentialLookup = linkedCredentialLookup;

  final String? _basePathOverride;
  final Filesystem? _fsOverride;
  final HomeStorage _storage;
  final ToolConfigGenerator _generator;
  final ProviderPersistenceStrategyResolver _persistenceResolver;
  final LinkedCredentialLookup? _linkedCredentialLookup;

  static bool _warnedMissingResolver = false;

  /// Atomic-write temp naming: `<catalog>.tmp.<micros>[.<counter>]`.
  static const _tempInfix = '.tmp.';
  static const _staleTempAge = Duration(seconds: 60);

  /// Catalog rows keyed by base path + cli, stamped with the file's identity.
  ///
  /// The stamp makes the cache self-validating across repository instances:
  /// provider rows are saved through whichever repository the settings UI
  /// owns, so an instance that loaded earlier must notice the new file.
  final Map<String, ({List<AppProviderConfig> providers, String stamp})>
  _diskCache = {};

  String _diskCacheKey(AgentId cli) => '$_basePath:${cli.value}';

  void _invalidateDiskCache([AgentId? cli]) {
    if (cli != null) {
      _diskCache.remove(_diskCacheKey(cli));
    } else {
      _diskCache.clear();
    }
  }

  /// File identity used to detect out-of-band rewrites, or null when stats are
  /// unavailable — callers must bypass the cache instead of trusting it.
  Future<String?> _fileStamp(String path) async {
    try {
      final stat = await _fs.stat(path);
      if (!stat.isFile) return 'missing';
      return '${stat.mtime?.microsecondsSinceEpoch ?? 0}:${stat.size ?? -1}';
    } on Object {
      return null;
    }
  }

  String get _basePath => _basePathOverride ?? _storage.paths.basePath;

  Filesystem get _fs => _fsOverride ?? _storage.fs;

  String providersPath(AgentId cli) =>
      _fs.pathContext.join(_basePath, 'providers', cli.value, 'providers.json');

  ProviderPersistenceContext get _persistenceContext =>
      ProviderPersistenceContext(
        storage: _storage,
        fs: _fs,
        basePath: _basePath,
        generator: _generator,
        resolveHome: _resolveHomeForPersistence,
        save: saveProviders,
      );

  ProviderPersistenceStrategy? _strategyFor(AgentId cli) =>
      _persistenceResolver.resolve(cli, _persistenceContext);

  String _resolveHomeForPersistence() {
    try {
      return _storage.home.trim();
    } on Object {
      return '';
    }
  }

  Future<List<AppProviderConfig>> loadProviders(
    AgentId cli, {
    bool importCredentialsFromGlobal = false,
    bool reconcileCredentials = true,
  }) async {
    final providers = await _loadProvidersFromDisk(cli);
    if (!reconcileCredentials) {
      return _resolveLinkedCredentials(providers);
    }
    // reconcileProviders already resolves linked credentials at its return;
    // resolving here too would run the lookup twice per load.
    return reconcileProviders(
      cli,
      providers,
      importCredentialsFromGlobal: importCredentialsFromGlobal,
    );
  }

  /// Re-runs credential reconciliation for providers already loaded from disk.
  Future<List<AppProviderConfig>> reconcileProviders(
    AgentId cli,
    List<AppProviderConfig> providers, {
    bool importCredentialsFromGlobal = false,
  }) async {
    final strategy = _strategyFor(cli);
    if (strategy == null) return _resolveLinkedCredentials(providers);
    if (importCredentialsFromGlobal && strategy is CredentialProbeSupport) {
      providers = await strategy.importOfficialCredentialsFromGlobal(
        _persistenceContext,
        providers,
      );
    }
    return _resolveLinkedCredentials(
      await strategy.reconcileLoaded(_persistenceContext, providers),
    );
  }

  Future<List<AppProviderConfig>> _loadProvidersFromDisk(AgentId cli) async {
    final key = _diskCacheKey(cli);
    final path = providersPath(cli);
    // Stat before reading: a write racing this load then stamps old content
    // with the new file identity only until the next load re-stats, never the
    // reverse.
    final stamp = await _fileStamp(path);
    if (stamp != null) {
      final cached = _diskCache[key];
      if (cached != null && cached.stamp == stamp) return cached.providers;
    }

    final snapshot = await _readCatalogSnapshot(cli, path);
    if (snapshot != null) {
      if (stamp != null) {
        _diskCache[key] = (providers: snapshot.providers, stamp: stamp);
      }
      return snapshot.providers;
    }
    final recovered = await _recoverInterruptedSave(cli, path);
    if (stamp != null) {
      _diskCache[key] = (providers: recovered, stamp: stamp);
    }
    return recovered;
  }

  Future<({List<AppProviderConfig> providers, String raw})?>
  _readCatalogSnapshot(AgentId cli, String path) async {
    if (!(await _fs.stat(path)).isFile) return null;
    final raw = await _fs.readString(path);
    if (raw == null) return null;
    return _decodeSnapshot(cli, raw);
  }

  ({List<AppProviderConfig> providers, String raw})? _decodeSnapshot(
    AgentId cli,
    String raw,
  ) {
    if (raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return (
        providers: _decodeCatalog(cli, Map<String, Object?>.from(decoded)),
        raw: raw,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  /// Adopts the newest catalog left behind as `<catalog>.tmp.*` by an atomic
  /// write whose rename never landed (process killed mid-save). Without this,
  /// such a save reads as an empty catalog and the rows vanish from the UI.
  Future<List<AppProviderConfig>> _recoverInterruptedSave(
    AgentId cli,
    String path,
  ) async {
    final List<({String path, int stamp})> candidates;
    try {
      candidates = await _tempSiblings(path);
    } on Object {
      return const [];
    }
    candidates.sort((a, b) => b.stamp.compareTo(a.stamp));
    for (final candidate in candidates) {
      final ({List<AppProviderConfig> providers, String raw})? snapshot;
      try {
        final raw = await _fs.readString(candidate.path);
        snapshot = raw == null ? null : _decodeSnapshot(cli, raw);
      } on Object {
        continue;
      }
      // A partial temp (killed before flush) fails to decode: keep looking.
      if (snapshot == null) continue;
      try {
        await _fs.atomicWrite(path, snapshot.raw);
        await _deleteStaleTemps(path);
      } on Object catch (error, stackTrace) {
        // Still serve the recovered rows; the primary stays missing until a
        // later save (or the next boot) can write it.
        AppLogger.instance.w(
          '[provider-catalog] recovered ${cli.value} catalog in memory '
          'but could not write it back: $error',
          error: error,
          stackTrace: stackTrace,
        );
        return snapshot.providers;
      }
      AppLogger.instance.w(
        '[provider-catalog] recovered ${cli.value} catalog from '
        '${_fs.pathContext.basename(candidate.path)}',
      );
      return snapshot.providers;
    }
    return const [];
  }

  Future<List<({String path, int stamp})>> _tempSiblings(String path) async {
    final ctx = _fs.pathContext;
    final dir = ctx.dirname(path);
    final prefix = '${ctx.basename(path)}$_tempInfix';
    final siblings = <({String path, int stamp})>[];
    for (final entry in await _fs.listDir(dir)) {
      if (entry.isDirectory || !entry.name.startsWith(prefix)) continue;
      final stamp = _tempStamp(entry.name);
      if (stamp == null) continue;
      siblings.add((path: ctx.join(dir, entry.name), stamp: stamp));
    }
    return siblings;
  }

  /// Microsecond stamp of a temp name (`<catalog>.tmp.<micros>[.<counter>]`).
  static int? _tempStamp(String name) {
    final marker = name.lastIndexOf(_tempInfix);
    if (marker < 0) return null;
    return int.tryParse(
      name.substring(marker + _tempInfix.length).split('.').first,
    );
  }

  /// Drops temp siblings old enough that no live writer can still own them.
  Future<void> _deleteStaleTemps(String path) async {
    final cutoff =
        DateTime.now().microsecondsSinceEpoch - _staleTempAge.inMicroseconds;
    try {
      for (final candidate in await _tempSiblings(path)) {
        if (candidate.stamp >= cutoff) continue;
        try {
          await _fs.removeRecursive(candidate.path);
        } on Object {
          // Best-effort: a stray temp never blocks a completed save.
        }
      }
    } on Object {
      // Best-effort cleanup only.
    }
  }

  Future<void> saveProviders(
    AgentId cli,
    List<AppProviderConfig> providers,
  ) async {
    final path = providersPath(cli);
    await _fs.ensureDir(_fs.pathContext.dirname(path));

    final previous = await _loadProvidersFromDisk(cli);
    final previousById = {for (final p in previous) p.id: p};
    final merged = [
      for (final provider in providers)
        _mergePreservedSecrets(
          provider.copyWith(cli: cli),
          previousById[provider.id],
        ),
    ]..sort((a, b) => a.name.compareTo(b.name));
    // Linked rows never persist a resolved key: the link is the credential,
    // and the stored key stays blank until materialization time.
    final persisted = [
      for (final provider in merged) _stripLinkedApiKey(provider),
    ];

    final encoded = <String, Object?>{
      for (final provider in persisted) provider.id: provider.toJson(),
    };

    final unknownTopLevel = await _loadUnknownTopLevel(path);
    unknownTopLevel.remove('providers');

    await _fs.atomicWrite(
      path,
      const JsonEncoder.withIndent(
        '  ',
      ).convert({...unknownTopLevel, 'providers': encoded}),
    );

    _invalidateDiskCache(cli);
    await _deleteStaleTemps(path);
    final resolved = await _resolveLinkedCredentials(persisted);
    await _strategyFor(cli)?.reconcileSaved(_persistenceContext, resolved);
  }

  Future<AppProviderConfig?> findById(AgentId cli, String id) async {
    final trimmed = id.trim();
    if (trimmed.isEmpty) return null;
    final all = await loadProviders(cli);
    for (final provider in all) {
      if (provider.id == trimmed) return provider;
    }
    return null;
  }

  static AppProviderConfig _mergePreservedSecrets(
    AppProviderConfig provider,
    AppProviderConfig? previous,
  ) {
    if (provider.replaceApiKey && provider.apiKey.isEmpty) {
      // The form chose a method that does not use a key. An empty value
      // here replaces the stored key instead of leaving it in place.
      return provider.credentialLink.isEmpty
          ? provider
          : provider.copyWith(credentialLink: '');
    }
    if (provider.credentialLink.trim().isNotEmpty) {
      // A link replaces the stored key — never preserve the old one.
      return provider;
    }
    if (previous == null) return provider;
    if (provider.apiKey.isNotEmpty || previous.apiKey.isEmpty) {
      return provider;
    }
    return provider.copyWith(apiKey: previous.apiKey);
  }

  /// In-memory apiKey + status resolution for credential-linked providers.
  /// Linked rows never persist the resolved key (see [saveProviders]).
  Future<List<AppProviderConfig>> _resolveLinkedCredentials(
    List<AppProviderConfig> providers,
  ) async {
    final lookup = _linkedCredentialLookup;
    if (lookup == null) {
      if (!_warnedMissingResolver &&
          providers.any((p) => p.credentialLink.trim().isNotEmpty)) {
        _warnedMissingResolver = true;
        AppLogger.instance.w(
          '[provider-credentials] no vault resolver installed; linked provider '
          'keys cannot be resolved',
        );
      }
      return providers;
    }
    var changed = false;
    final resolved = <AppProviderConfig>[];
    for (final provider in providers) {
      final link = provider.credentialLink.trim();
      if (link.isEmpty) {
        resolved.add(provider);
        continue;
      }
      String? secret;
      try {
        secret = await lookup(link);
      } on Object {
        secret = null;
      }
      final value = (secret == null || secret.isEmpty) ? '' : secret;
      resolved.add(
        provider.copyWith(
          apiKey: value,
          credentialStatus: value.isEmpty ? 'missing' : 'ready',
        ),
      );
      changed = true;
    }
    return changed ? resolved : providers;
  }

  static AppProviderConfig _stripLinkedApiKey(AppProviderConfig provider) {
    if (provider.credentialLink.trim().isEmpty) return provider;
    if (provider.apiKey.isEmpty) return provider;
    return provider.copyWith(apiKey: '');
  }

  List<AppProviderConfig> _decodeCatalog(
    AgentId cli,
    Map<String, Object?> json,
  ) {
    final raw = json['providers'];
    if (raw is! Map) return const [];

    final providers = <AppProviderConfig>[];
    for (final entry in raw.entries) {
      if (entry.value is! Map) continue;
      final map = Map<String, Object?>.from(entry.value as Map);
      map.putIfAbsent('id', () => entry.key as String);
      map['cli'] = cli.value;
      providers.add(AppProviderConfig.fromJson(map, cliFallback: cli));
    }
    providers.sort((a, b) => a.name.compareTo(b.name));
    return providers;
  }

  Future<Map<String, Object?>> _loadUnknownTopLevel(String path) async {
    if (!(await _fs.stat(path)).isFile) return {};
    try {
      final raw = await _fs.readString(path);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final entry in decoded.entries)
          if (entry.key != 'providers') entry.key: entry.value,
      };
    } on Object {
      return {};
    }
  }
}
