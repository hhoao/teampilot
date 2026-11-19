import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'dart:convert';

import 'package:teampilot_common/agent_id.dart';
import 'package:meta/meta.dart';

import '../utils/logging/logger.dart';

import '../models/app_provider_config.dart';
import '../services/cli/claude/provider/claude_provider_credentials_service.dart';
import '../services/cli/codex/provider/codex_provider_credentials_service.dart';
import '../services/cli/cursor/provider/cursor_provider_credentials_service.dart';
import '../services/io/filesystem.dart';
import '../services/provider/tool_config_generator.dart';
import '../services/cli/claude/provider_persistence.dart';
import '../services/cli/codex/provider_persistence.dart';
import '../services/cli/cursor/provider_persistence.dart';
import '../services/cli/flashskyai/provider_persistence.dart';
import '../services/cli/opencode/provider_persistence.dart';
import '../services/storage/home_storage.dart';
import 'provider_persistence/provider_persistence_strategy.dart';

export 'provider_persistence/provider_persistence_strategy.dart'
    show AppProviderRepositoryException;

/// Returns the linked managed entry's secret value, or null when the entry
/// or its secret is missing. Injected by the app shell.
typedef LinkedCredentialLookup =
    Future<String?> Function(String managedProviderId);

class AppProviderRepository implements AppProviderCatalog {
  /// Process-wide lookup used by repositories created outside the app shell
  /// (CLI launch resolvers, cross-machine bridges).
  ///
  /// Installed once by the composition root (`AppShell`) before any launch
  /// path can read providers. Prefer the explicit constructor argument when a
  /// caller has the lookup in hand; this default exists because several
  /// launch-time helpers construct repositories deep in CLI capability code.
  static LinkedCredentialLookup? get defaultLinkedCredentialLookup =>
      _defaultLinkedCredentialLookup;
  static LinkedCredentialLookup? _defaultLinkedCredentialLookup;

  static bool get hasDefaultLinkedCredentialLookup =>
      _defaultLinkedCredentialLookup != null;

  static void installDefaultLinkedCredentialLookup(
    LinkedCredentialLookup lookup,
  ) {
    _defaultLinkedCredentialLookup = lookup;
  }

  @visibleForTesting
  static void resetDefaultLinkedCredentialLookup() {
    _defaultLinkedCredentialLookup = null;
  }

  AppProviderRepository({
    String? basePath,
    ToolConfigGenerator? generator,
    Filesystem? fs,
    required HomeStorage storage,
    ClaudeProviderCredentialsService? claudeCredentialsService,
    CursorProviderCredentialsService? cursorCredentialsService,
    CodexProviderCredentialsService? codexCredentialsService,
    LinkedCredentialLookup? linkedCredentialLookup,
  }) : _basePathOverride = basePath,
       _generator = generator ?? const ToolConfigGenerator(),
       _fsOverride = fs,
       _storage = storage,
       _claudeCredentialsServiceOverride = claudeCredentialsService,
       _cursorCredentialsServiceOverride = cursorCredentialsService,
       _codexCredentialsServiceOverride = codexCredentialsService,
       _linkedCredentialLookup = linkedCredentialLookup;

  final String? _basePathOverride;
  final Filesystem? _fsOverride;
  final HomeStorage _storage;
  final ToolConfigGenerator _generator;
  final ClaudeProviderCredentialsService? _claudeCredentialsServiceOverride;
  final CursorProviderCredentialsService? _cursorCredentialsServiceOverride;
  final CodexProviderCredentialsService? _codexCredentialsServiceOverride;
  final LinkedCredentialLookup? _linkedCredentialLookup;

  static bool _warnedMissingResolver = false;

  final Map<String, List<AppProviderConfig>> _diskCache = {};

  String _diskCacheKey(AgentId cli) => '$_basePath:${cli.value}';

  void _invalidateDiskCache([AgentId? cli]) {
    if (cli != null) {
      _diskCache.remove(_diskCacheKey(cli));
    } else {
      _diskCache.clear();
    }
  }

  String get _basePath => _basePathOverride ?? _storage.paths.basePath;

  Filesystem get _fs => _fsOverride ?? _storage.fs;

  ClaudeProviderCredentialsService get _claudeCredentials =>
      _claudeCredentialsServiceOverride ??
      ClaudeProviderCredentialsService(
        storage: _storage,
        fs: _fs,
        basePath: _basePath,
      );

  CursorProviderCredentialsService get _cursorCredentials =>
      _cursorCredentialsServiceOverride ??
      CursorProviderCredentialsService(
        storage: _storage,
        fs: _fs,
        basePath: _basePath,
      );

  CodexProviderCredentialsService get _codexCredentials =>
      _codexCredentialsServiceOverride ??
      CodexProviderCredentialsService(
        storage: _storage,
        fs: _fs,
        basePath: _basePath,
      );

  String providersPath(AgentId cli) =>
      _fs.pathContext.join(_basePath, 'providers', cli.value, 'providers.json');

  /// Per-CLI persistence strategies (credential probing + native config),
  /// wired with this repository's collaborators. Replaces the former per-CLI
  /// `switch` blocks; each CLI's logic lives in its own strategy file.
  late final Map<AgentId, ProviderPersistenceStrategy> _strategies = {
    const AgentId('claude'): ClaudeProviderPersistence(
      credentials: _claudeCredentials,
    ),
    const AgentId('cursor'): CursorProviderPersistence(
      credentials: _cursorCredentials,
    ),
    const AgentId('codex'): CodexProviderPersistence(
      credentials: _codexCredentials,
    ),
    const AgentId('opencode'): const OpencodeProviderPersistence(),
    const AgentId('flashskyai'): const FlashskyaiProviderPersistence(),
  };

  ProviderPersistenceContext get _persistenceContext =>
      ProviderPersistenceContext(
        fs: _fs,
        basePath: _basePath,
        generator: _generator,
        resolveHome: _resolveHomeForPersistence,
        save: saveProviders,
      );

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
    final strategy = _strategies[cli];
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
    final cached = _diskCache[_diskCacheKey(cli)];
    if (cached != null) return cached;

    final path = providersPath(cli);
    if (!(await _fs.stat(path)).isFile) {
      _diskCache[_diskCacheKey(cli)] = const [];
      return const [];
    }
    try {
      final raw = await _fs.readString(path);
      if (raw == null || raw.isEmpty) {
        _diskCache[_diskCacheKey(cli)] = const [];
        return const [];
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        _diskCache[_diskCacheKey(cli)] = const [];
        return const [];
      }
      final providers = _decodeCatalog(cli, Map<String, Object?>.from(decoded));
      _diskCache[_diskCacheKey(cli)] = providers;
      return providers;
    } on FormatException {
      _diskCache[_diskCacheKey(cli)] = const [];
      return const [];
    } on TypeError {
      _diskCache[_diskCacheKey(cli)] = const [];
      return const [];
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
    final resolved = await _resolveLinkedCredentials(persisted);
    await _strategies[cli]?.reconcileSaved(_persistenceContext, resolved);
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
    // Resolve the default at read time: the app installs it after some
    // repositories (vault cubit, managed resolver) have already been built.
    final lookup = _linkedCredentialLookup ?? defaultLinkedCredentialLookup;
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
