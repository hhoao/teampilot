import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../io/filesystem.dart';
import '../storage/home_storage.dart';

export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show ApiModelCatalogProtocol;

/// Disk-cache payload for a provider's model IDs.
class ApiModelCatalogCacheEntry {
  const ApiModelCatalogCacheEntry({
    required this.fetchedAtMs,
    required this.modelIds,
  });

  final int fetchedAtMs;
  final List<String> modelIds;

  Map<String, Object?> toJson() => {
    'fetchedAtMs': fetchedAtMs,
    'modelIds': modelIds,
  };

  factory ApiModelCatalogCacheEntry.fromJson(Map<String, Object?> json) {
    final rawIds = json['modelIds'];
    final ids = rawIds is List
        ? (rawIds
              .map((value) => value.toString().trim())
              .where((value) => value.isNotEmpty)
              .toSet()
              .toList()
            ..sort())
        : const <String>[];
    return ApiModelCatalogCacheEntry(
      fetchedAtMs: (json['fetchedAtMs'] as num?)?.toInt() ?? 0,
      modelIds: ids,
    );
  }
}

/// Fetches and caches model IDs from an API-compatible provider endpoint.
class ApiModelCatalogService implements AgentApiModelCatalog {
  ApiModelCatalogService({
    required HomeStorage storage,
    required this.protocol,
    required this.cacheDirectory,
    @visibleForTesting Filesystem? fs,
    @visibleForTesting String? basePath,
    http.Client? httpClient,
    this.cacheTtl = const Duration(hours: 6),
  }) : _storage = storage,
       _fsOverride = fs,
       _basePathOverride = basePath?.trim(),
       _httpClient = httpClient ?? http.Client();

  final HomeStorage _storage;
  final ApiModelCatalogProtocol protocol;
  final String cacheDirectory;
  final Duration cacheTtl;

  final Filesystem? _fsOverride;
  final String? _basePathOverride;
  final http.Client _httpClient;

  final Map<String, ApiModelCatalogCacheEntry> _memory = {};
  final Map<String, Future<void>> _inFlight = {};
  final _CatalogUpdatesNotifier _catalogUpdates = _CatalogUpdatesNotifier();
  String? _lastResolvedBasePath;

  Listenable get catalogUpdates => _catalogUpdates;

  /// Source key for [providerId]. With an API-key [provider], providers that
  /// resolve to the same `/models` endpoint share one entry; without one (or
  /// for account-scoped rows whose token is not the endpoint's), the id is the
  /// key.
  ///
  /// Must stay in sync with the `modelCatalogSourceKey` overrides on
  /// `ClaudeProviderCapability` and `CodexProviderCapability`: the menu derives
  /// its loading key from those, and it has to equal this cache key.
  String _sourceKey(String providerId, AppProviderConfig? provider) {
    final id = providerId.trim();
    if (provider == null || provider.apiKey.trim().isEmpty) return id;
    return apiModelCatalogSourceKey(provider.baseUrl, protocol);
  }

  List<String> modelIdsFor({
    required String providerId,
    AppProviderConfig? provider,
  }) {
    final entry = _memory[_sourceKey(providerId, provider)];
    return entry == null ? const [] : List<String>.unmodifiable(entry.modelIds);
  }

  Future<void> ensureLoaded({
    required String providerId,
    required AppProviderConfig provider,
    String? accessToken,
    bool forceRefresh = false,
  }) {
    final id = providerId.trim();
    final token = accessToken?.trim() ?? '';
    if (id.isEmpty || (provider.apiKey.trim().isEmpty && token.isEmpty)) {
      return Future.value();
    }
    final key = _sourceKey(id, provider);
    if (!forceRefresh && _isFresh(_memory[key])) return Future.value();

    final existing = _inFlight[key];
    if (existing != null) return existing;

    final task =
        _load(
          key,
          provider: provider,
          accessToken: token,
          forceRefresh: forceRefresh,
        ).whenComplete(() {
          _inFlight.remove(key);
        });
    _inFlight[key] = task;
    return task;
  }

  @visibleForTesting
  Future<void> writeCacheForTest({
    required String providerId,
    AppProviderConfig? provider,
    required ApiModelCatalogCacheEntry entry,
  }) async {
    final key = _sourceKey(providerId, provider);
    _memory[key] = entry;
    final roots = await _resolveStorage();
    await _writeDiskCache(roots, key, entry);
  }

  Future<void> _load(
    String sourceKey, {
    required AppProviderConfig provider,
    required bool forceRefresh,
    String accessToken = '',
  }) async {
    final roots = await _resolveStorage();
    var entry = _memory[sourceKey];
    if (entry == null) {
      entry = await _readDiskCache(roots, sourceKey);
      if (entry != null) {
        _memory[sourceKey] = entry;
        _catalogUpdates.bump();
      }
    }
    if (!forceRefresh && _isFresh(entry)) return;

    final fetched = await _fetchLive(provider, accessToken: accessToken);
    if (fetched != null) {
      _memory[sourceKey] = fetched;
      try {
        await _writeDiskCache(roots, sourceKey, fetched);
      } on Object {
        // Keep a successful live response in memory when disk is unavailable.
      }
      _catalogUpdates.bump();
    }
  }

  Future<ApiModelCatalogCacheEntry?> _fetchLive(
    AppProviderConfig provider, {
    String accessToken = '',
  }) async {
    try {
      final response = await _httpClient
          .get(
            apiModelCatalogModelsUri(provider.baseUrl, protocol),
            headers: _headers(provider, accessToken: accessToken),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final modelIds = parseModelIds(jsonDecode(response.body));
      if (modelIds.isEmpty) return null;
      return ApiModelCatalogCacheEntry(
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        modelIds: modelIds,
      );
    } on Object {
      return null;
    }
  }

  Map<String, String> _headers(
    AppProviderConfig provider, {
    String accessToken = '',
  }) {
    final token = accessToken.trim();
    if (token.isNotEmpty) {
      // Claude Code's OAuth access token is a bearer credential; the beta
      // header opts into the OAuth-authenticated endpoints.
      return switch (protocol) {
        ApiModelCatalogProtocol.openAi => {'Authorization': 'Bearer $token'},
        ApiModelCatalogProtocol.anthropic => {
          'Authorization': 'Bearer $token',
          'anthropic-version': '2023-06-01',
          'anthropic-beta': 'oauth-2025-04-20',
        },
      };
    }
    final key = provider.apiKey.trim();
    return switch (protocol) {
      ApiModelCatalogProtocol.openAi => {'Authorization': 'Bearer $key'},
      ApiModelCatalogProtocol.anthropic => {
        'x-api-key': key,
        'anthropic-version': '2023-06-01',
      },
    };
  }

  Future<_ResolvedStorage> _resolveStorage() async {
    final fsOverride = _fsOverride;
    final basePathOverride = _basePathOverride;
    assert(
      (fsOverride == null) == (basePathOverride == null),
      'Test overrides must be provided together: fs and basePath, or neither.',
    );
    if (fsOverride != null && basePathOverride != null) {
      _syncMemoryForBasePath(basePathOverride);
      return _ResolvedStorage(fs: fsOverride, basePath: basePathOverride);
    }
    final snap = _storage.context;
    _syncMemoryForBasePath(snap.teampilotRoot);
    return _ResolvedStorage(fs: snap.fs, basePath: snap.teampilotRoot);
  }

  void _syncMemoryForBasePath(String basePath) {
    if (_lastResolvedBasePath != null && _lastResolvedBasePath != basePath) {
      _memory.clear();
    }
    _lastResolvedBasePath = basePath;
  }

  bool _isFresh(ApiModelCatalogCacheEntry? entry) {
    if (entry == null || entry.modelIds.isEmpty) return false;
    final age = DateTime.now().millisecondsSinceEpoch - entry.fetchedAtMs;
    return age >= 0 && age < cacheTtl.inMilliseconds;
  }

  String _cacheFilePath(_ResolvedStorage roots, String sourceKey) {
    final slug = sourceKey
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final capped = slug.length > 64 ? slug.substring(0, 64) : slug;
    // A key made only of non-alphanumerics collapses to an empty slug; keep a
    // readable prefix so the file is not just `-<hash>.json`.
    final name = capped.isEmpty ? 'cache' : capped;
    final digest = sha256.convert(utf8.encode(sourceKey)).toString();
    return roots.fs.pathContext.join(
      roots.basePath,
      'cache',
      cacheDirectory,
      '$name-${digest.substring(0, 8)}.json',
    );
  }

  Future<ApiModelCatalogCacheEntry?> _readDiskCache(
    _ResolvedStorage roots,
    String sourceKey,
  ) async {
    final path = _cacheFilePath(roots, sourceKey);
    final stat = await roots.fs.stat(path);
    if (!stat.isFile) return null;
    final text = await roots.fs.readString(path);
    if (text == null) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      return ApiModelCatalogCacheEntry.fromJson(
        Map<String, Object?>.from(decoded),
      );
    } on Object {
      return null;
    }
  }

  Future<void> _writeDiskCache(
    _ResolvedStorage roots,
    String sourceKey,
    ApiModelCatalogCacheEntry entry,
  ) async {
    final path = _cacheFilePath(roots, sourceKey);
    await roots.fs.ensureDir(roots.fs.pathContext.dirname(path));
    await roots.fs.writeString(path, jsonEncode(entry.toJson()));
  }

  static List<String> parseModelIds(Object? payload) {
    final rawItems = payload is Map
        ? payload['data']
        : payload is List
        ? payload
        : null;
    if (rawItems is! List) return const [];

    final ids = <String>{};
    for (final item in rawItems) {
      final id = item is Map ? item['id']?.toString().trim() ?? '' : '';
      if (id.isNotEmpty) ids.add(id);
    }
    return ids.toList()..sort();
  }
}

class _ResolvedStorage {
  const _ResolvedStorage({required this.fs, required this.basePath});

  final Filesystem fs;
  final String basePath;
}

class _CatalogUpdatesNotifier extends ChangeNotifier {
  void bump() => notifyListeners();
}
