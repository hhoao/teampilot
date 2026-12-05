import 'antigravity_model_catalog.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'dart:convert';
import 'dart:io' show Process;

import 'package:flutter/foundation.dart';


typedef AntigravityModelsProcessRunner =
    Future<AntigravityModelsProcessResult> Function(
      String executable,
      List<String> arguments, {
      Map<String, String>? environment,
      String? workingDirectory,
    });

class AntigravityModelsProcessResult {
  const AntigravityModelsProcessResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
}

class AntigravityModelsCacheEntry {
  const AntigravityModelsCacheEntry({
    required this.fetchedAtMs,
    required this.modelIds,
  });

  final int fetchedAtMs;
  final List<String> modelIds;

  Map<String, Object?> toJson() => {
    'fetchedAtMs': fetchedAtMs,
    'modelIds': modelIds,
  };

  factory AntigravityModelsCacheEntry.fromJson(Map<String, Object?> json) {
    final rawIds = json['modelIds'];
    return AntigravityModelsCacheEntry(
      fetchedAtMs: (json['fetchedAtMs'] as num?)?.toInt() ?? 0,
      modelIds: rawIds is List
          ? rawIds.map((e) => e.toString()).where((s) => s.isNotEmpty).toList()
          : const [],
    );
  }
}

/// Fetches and caches `agy models` for the Antigravity model picker.
///
/// The CLI prints `<slug>\t<label>` per line; effort is folded into the slug
/// (`-high`/`-medium`/`-low`), while the ACP adapter's `model` config id is
/// collapsed ([AntigravityModelCatalog.collapse]) and effort stays a separate
/// option. The catalog therefore lists collapsed ids and dedupes the tiers.
/// Source key for the single CLI-global Antigravity catalog. The provider
/// capability returns this same value so the menu's loading key and the
/// service's cache key cannot drift.
const antigravityCliModelSourceKey = 'antigravity-cli';

class AntigravityModelsService {
  AntigravityModelsService({
    AgentHomeStorage? storage,
    @visibleForTesting AgentWritableFileSystem? fs,
    @visibleForTesting String? basePath,
    this.executable = 'agy',
    AntigravityModelsProcessRunner? processRunner,
    this.cacheTtl = const Duration(hours: 6),
    this.timeout = const Duration(seconds: 20),
  }) : _storage = storage,
       _fsOverride = fs,
       _basePathOverride = basePath?.trim(),
       _processRunner = processRunner ?? _defaultProcessRunner;

  static const _globalCacheKey = antigravityCliModelSourceKey;

  final AgentHomeStorage? _storage;
  final AgentWritableFileSystem? _fsOverride;
  final String? _basePathOverride;
  final String executable;
  final AntigravityModelsProcessRunner _processRunner;
  final Duration cacheTtl;
  final Duration timeout;

  final Map<String, AntigravityModelsCacheEntry> _memory = {};
  final Map<String, Future<void>> _inFlight = {};
  final _CatalogUpdatesNotifier _catalogUpdates = _CatalogUpdatesNotifier();
  String? _lastBasePath;

  Listenable get catalogUpdates => _catalogUpdates;

  /// [providerId] is accepted for call-site compatibility; the CLI catalog is
  /// global, so every provider reads the same entry.
  List<String> modelIdsFor({String providerId = ''}) =>
      _memory[_globalCacheKey] == null
      ? const []
      : List<String>.unmodifiable(_memory[_globalCacheKey]!.modelIds);

  /// [providerId] is accepted for call-site compatibility; the probe is
  /// CLI-global, so the single [_globalCacheKey] entry is refreshed regardless.
  Future<void> ensureLoaded({
    required String providerId,
    String? executable,
    bool forceRefresh = false,
  }) {
    final key = _globalCacheKey;
    if (!forceRefresh && _isFresh(_memory[key])) return Future.value();
    final existing = _inFlight[key];
    if (existing != null) return existing;
    final task = _load(key, executable: executable, forceRefresh: forceRefresh)
        .whenComplete(() {
          // Block body: returning the removed future would make whenComplete wait
          // on itself and never complete.
          _inFlight.remove(key);
        });
    _inFlight[key] = task;
    return task;
  }

  Future<void> _load(
    String cacheKey, {
    String? executable,
    required bool forceRefresh,
  }) async {
    final roots = await _resolveStorage();
    var entry = _memory[cacheKey];
    if (entry == null) {
      entry = await _readDiskCache(roots, cacheKey);
      if (entry != null) {
        _memory[cacheKey] = entry;
        _catalogUpdates.bump();
      }
    }
    if (!forceRefresh && _isFresh(entry)) return;

    final fetched = await _fetchLive(executable: executable);
    if (fetched != null) {
      _memory[cacheKey] = fetched;
      try {
        await _writeDiskCache(roots, cacheKey, fetched);
      } on Object {
        // Memory is already populated; a disk failure must not hide the live
        // result from the open menu.
      }
      _catalogUpdates.bump();
    }
  }

  Future<AntigravityModelsCacheEntry?> _fetchLive({String? executable}) async {
    final resolved = executable?.trim().isNotEmpty == true
        ? executable!.trim()
        : executableOrDefault;
    if (resolved.isEmpty) return null;

    final result = await _processRunner(resolved, const ['models']);
    if (result.exitCode != 0) return null;
    final ids = <String>[];
    for (final raw in AntigravityModelCatalog.parseModels(result.stdout)) {
      final id = AntigravityModelCatalog.collapse(raw);
      if (id.isEmpty || ids.contains(id)) continue;
      ids.add(id);
    }
    if (ids.isEmpty) return null;
    return AntigravityModelsCacheEntry(
      fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
      modelIds: List<String>.unmodifiable(ids),
    );
  }

  String get executableOrDefault =>
      executable.trim().isEmpty ? 'agy' : executable.trim();

  Future<_ResolvedStorage> _resolveStorage() async {
    final fs = _fsOverride;
    final basePath = _basePathOverride;
    if (fs != null && basePath != null) {
      _sync(basePath);
      return _ResolvedStorage(fs: fs, basePath: basePath);
    }
    final home = _storage;
    if (home == null) {
      throw StateError('AntigravityModelsService needs storage or fs+basePath');
    }
    _sync(home.paths.basePath);
    return _ResolvedStorage(fs: home.fs, basePath: home.paths.basePath);
  }

  void _sync(String basePath) {
    if (_lastBasePath != null && _lastBasePath != basePath) _memory.clear();
    _lastBasePath = basePath;
  }

  bool _isFresh(AntigravityModelsCacheEntry? entry) {
    if (entry == null || entry.modelIds.isEmpty) return false;
    final age = DateTime.now().millisecondsSinceEpoch - entry.fetchedAtMs;
    return age >= 0 && age < cacheTtl.inMilliseconds;
  }

  String _cacheFilePath(_ResolvedStorage roots, String key) => roots
      .fs
      .pathContext
      .join(roots.basePath, 'cache', 'antigravity_models', '$key.json');

  Future<AntigravityModelsCacheEntry?> _readDiskCache(
    _ResolvedStorage roots,
    String key,
  ) async {
    final raw = await roots.fs.readString(_cacheFilePath(roots, key));
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return AntigravityModelsCacheEntry.fromJson(
        decoded.cast<String, Object?>(),
      );
    } on FormatException {
      return null;
    }
  }

  Future<void> _writeDiskCache(
    _ResolvedStorage roots,
    String key,
    AntigravityModelsCacheEntry entry,
  ) async {
    final path = _cacheFilePath(roots, key);
    await roots.fs.ensureDir(roots.fs.pathContext.dirname(path));
    await roots.fs.atomicWrite(path, jsonEncode(entry.toJson()));
  }

  static Future<AntigravityModelsProcessResult> _defaultProcessRunner(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) async {
    try {
      final result = await Process.run(
        executable,
        arguments,
        environment: environment,
        workingDirectory: workingDirectory,
      ).timeout(const Duration(seconds: 20));
      return AntigravityModelsProcessResult(
        exitCode: result.exitCode,
        stdout: result.stdout.toString(),
        stderr: result.stderr.toString(),
      );
    } on Object catch (error) {
      return AntigravityModelsProcessResult(
        exitCode: -1,
        stdout: '',
        stderr: error.toString(),
      );
    }
  }
}

class _ResolvedStorage {
  const _ResolvedStorage({required this.fs, required this.basePath});

  final AgentWritableFileSystem fs;
  final String basePath;
}

class _CatalogUpdatesNotifier extends ChangeNotifier {
  void bump() => notifyListeners();
}
