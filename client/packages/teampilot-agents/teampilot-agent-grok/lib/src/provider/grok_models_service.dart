import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, Platform, Process;

import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../grok_constants.dart';

/// Account model catalog reported by an `initialize` + `session/new` probe.
///
/// Grok answers `session/new` with the models the signed-in account can launch
/// (`models.availableModels`) plus the session config options. There is no
/// bundled fallback: models ship and retire on the server, so an offline list
/// would offer dead ids.
@immutable
class GrokModelsSnapshot {
  const GrokModelsSnapshot({
    required this.modelIds,
    this.defaultModelId = '',
    this.names = const {},
    this.descriptions = const {},
    this.contextWindows = const {},
    this.effortOptions = const {},
    this.configOptions = const [],
    this.fetchedAtMs = 0,
  });

  final List<String> modelIds;
  final String defaultModelId;

  /// Display name per model id (`grok-4.7` → `Grok 4.7`).
  final Map<String, String> names;

  /// Capability summary per model id.
  final Map<String, String> descriptions;

  /// `_meta.totalContextTokens` per model id.
  final Map<String, int> contextWindows;

  /// Reasoning-effort levels per model id, in the agent's order.
  final Map<String, List<String>> effortOptions;

  /// Session config options the same `session/new` answer reported, minus the
  /// `model` option (the compose surface owns the model selector).
  final List<AcpConfigOptionDescriptor> configOptions;

  /// When this catalog was captured (epoch ms); 0 means "unknown".
  final int fetchedAtMs;

  /// Same catalog stamped with a capture time.
  GrokModelsSnapshot withFetchedAt(int ms) => GrokModelsSnapshot(
    modelIds: modelIds,
    defaultModelId: defaultModelId,
    names: names,
    descriptions: descriptions,
    contextWindows: contextWindows,
    effortOptions: effortOptions,
    configOptions: configOptions,
    fetchedAtMs: ms,
  );

  /// Builds a snapshot from one probe answer; null when it reported no models.
  static GrokModelsSnapshot? fromProbe(AcpSessionProbeResult result) {
    if (result.models.isEmpty) return null;
    final names = <String, String>{};
    final descriptions = <String, String>{};
    final windows = <String, int>{};
    final efforts = <String, List<String>>{};
    for (final model in result.models) {
      if (model.name.isNotEmpty) names[model.id] = model.name;
      if (model.description.isNotEmpty) {
        descriptions[model.id] = model.description;
      }
      final window = model.contextWindow;
      if (window != null) windows[model.id] = window;
      if (model.effortLevels.isNotEmpty) {
        efforts[model.id] = model.effortLevels;
      }
    }
    return GrokModelsSnapshot(
      modelIds: List<String>.unmodifiable(result.models.map((m) => m.id)),
      defaultModelId: result.currentModelId?.trim() ?? '',
      names: Map<String, String>.unmodifiable(names),
      descriptions: Map<String, String>.unmodifiable(descriptions),
      contextWindows: Map<String, int>.unmodifiable(windows),
      effortOptions: {
        for (final entry in efforts.entries)
          entry.key: List<String>.unmodifiable(entry.value),
      },
      configOptions: result.configOptions,
      fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }
}

/// Runs one short-lived `grok agent stdio` handshake against [probeHome].
///
/// [environment] already carries `GROK_HOME` and the auth material the probe
/// needs; the opener must not touch the user's global `~/.grok`.
typedef GrokAcpModelsOpener =
    Future<GrokModelsSnapshot?> Function({
      required String executable,
      required String probeHome,
      required Map<String, String> environment,
      required Duration timeout,
    });

/// Fetches and caches grok's live model catalog for the pickers.
///
/// Grok only reports models in the authenticated `session/new` answer, so the
/// probe mints a short-lived access token from [authority] (the same lease a
/// headless one-shot uses), writes it as an access-only `auth.json` into a
/// throwaway `GROK_HOME`, and reads `models.availableModels` back. An API-key
/// provider row skips the lease and passes `XAI_API_KEY` instead. Results are
/// cached per provider in memory and on disk for six hours.
class GrokModelsService {
  GrokModelsService({
    AgentHomeStorage? storage,
    @visibleForTesting AgentWritableFileSystem? fs,
    @visibleForTesting String? basePath,
    this.authority,
    this.executable = GrokConstants.executableName,
    GrokAcpModelsOpener? opener,
    this.cacheTtl = const Duration(hours: 6),
    this.probeTimeout = const Duration(seconds: 20),
  }) : _storage = storage,
       _fsOverride = fs,
       _basePathOverride = basePath?.trim(),
       _opener = opener ?? _defaultOpener;

  static const _globalCacheKey = '_global';

  final AgentHomeStorage? _storage;
  final AgentWritableFileSystem? _fsOverride;
  final String? _basePathOverride;
  final String executable;

  /// Control-plane owner of the xAI refresh token.
  final AgentOAuthCredentialAuthority? authority;

  final GrokAcpModelsOpener _opener;
  final Duration cacheTtl;
  final Duration probeTimeout;

  final Map<String, GrokModelsSnapshot> _memory = {};
  final Map<String, Future<void>> _inFlight = {};
  final _CatalogUpdatesNotifier _catalogUpdates = _CatalogUpdatesNotifier();
  String? _lastBasePath;

  Listenable get catalogUpdates => _catalogUpdates;

  List<String> modelIdsFor({required String providerId}) =>
      _memory[_cacheKey(providerId)]?.modelIds ?? const [];

  String defaultModelIdFor({required String providerId}) =>
      _memory[_cacheKey(providerId)]?.defaultModelId.trim() ?? '';

  /// Friendly label for [modelId], or null when the catalog has no name.
  String? modelNameFor({required String providerId, required String modelId}) {
    final name = _memory[_cacheKey(providerId)]?.names[modelId.trim()]?.trim();
    return name == null || name.isEmpty ? null : name;
  }

  /// Capability summary for [modelId], when reported.
  String? modelDescriptionFor({
    required String providerId,
    required String modelId,
  }) {
    final text = _memory[_cacheKey(providerId)]?.descriptions[modelId.trim()]
        ?.trim();
    return text == null || text.isEmpty ? null : text;
  }

  /// Context window the account reports for [modelId], or null.
  int? contextWindowFor({
    required String providerId,
    required String modelId,
  }) => _memory[_cacheKey(providerId)]?.contextWindows[modelId.trim()];

  /// Reasoning-effort levels the account reports for [modelId].
  List<String> effortOptionsFor({
    required String providerId,
    required String modelId,
  }) =>
      _memory[_cacheKey(providerId)]?.effortOptions[modelId.trim()] ?? const [];

  /// Session config options the last probe reported for [providerId].
  ///
  /// Null when this provider has no cached catalog yet.
  List<AcpConfigOptionDescriptor>? configOptionsFor({
    required String providerId,
  }) => _memory[_cacheKey(providerId)]?.configOptions;

  /// Probes once per provider unless a fresh entry already exists.
  Future<void> ensureLoaded({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) {
    final key = _cacheKey(providerId);
    if (!forceRefresh && _isFresh(_memory[key])) return Future.value();
    final existing = _inFlight[key];
    if (existing != null) return existing;
    final task =
        _load(
          key,
          providerId: providerId,
          provider: provider,
          executable: executable,
          forceRefresh: forceRefresh,
        ).whenComplete(() {
          _inFlight.remove(key);
        });
    _inFlight[key] = task;
    return task;
  }

  Future<void> _load(
    String cacheKey, {
    required String providerId,
    required AppProviderConfig? provider,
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

    final fetched = await _fetchLive(
      roots,
      providerId: providerId,
      provider: provider,
      executable: executable,
    );
    if (fetched == null) return;
    final live = fetched.fetchedAtMs == 0
        ? fetched.withFetchedAt(DateTime.now().millisecondsSinceEpoch)
        : fetched;
    _memory[cacheKey] = live;
    try {
      await _writeDiskCache(roots, cacheKey, live);
    } on Object {
      // Memory is already populated; a disk failure must not hide the live
      // result from the open menu.
    }
    _catalogUpdates.bump();
  }

  Future<GrokModelsSnapshot?> _fetchLive(
    _ResolvedStorage roots, {
    required String providerId,
    required AppProviderConfig? provider,
    String? executable,
  }) async {
    final probeHome = roots.fs.pathContext.join(
      roots.basePath,
      'tmp',
      'grok-models',
      _safeSegment(providerId),
      'home',
    );
    await roots.fs.ensureDir(probeHome);

    final environment = <String, String>{
      ...Platform.environment,
      GrokConstants.homeEnvKey: probeHome,
      'GROK_DISABLE_AUTOUPDATER': '1',
    }..removeWhere(
      (key, _) =>
          key == 'GROK_CONFIG' ||
          key == 'GROK_CONFIG_PATH' ||
          key == 'GROK_DEPLOYMENT_KEY',
    );

    // A stale auth.json from an earlier probe would win over both the key and
    // the shim below; the probe owns this home, so drop it every run.
    final authPath = roots.fs.pathContext.join(
      probeHome,
      GrokConstants.authFileName,
    );
    if ((await roots.fs.stat(authPath)).exists) {
      await roots.fs.removeRecursive(authPath);
    }

    final apiKey = provider?.apiKey.trim() ?? '';
    if (apiKey.isNotEmpty) {
      environment[GrokConstants.apiKeyEnvKey] = apiKey;
    } else {
      // `grok agent stdio` does not accept the access-only auth.json a headless
      // one-shot uses: it only treats the seat as signed in after an
      // `authenticate` that runs the external auth provider. Wire the minted
      // lease as that provider, the same contract a real seat's shim uses.
      environment.remove(GrokConstants.apiKeyEnvKey);
      final lease = await _lease(providerId);
      if (lease == null) return null;
      final shim = await _writeLeaseShim(roots, probeHome, lease);
      environment[GrokConstants.authProviderCommandEnvKey] = _shCommand(shim);
    }

    final resolved = executable?.trim().isNotEmpty == true
        ? executable!.trim()
        : (this.executable.trim().isEmpty
              ? GrokConstants.executableName
              : this.executable);
    return _opener(
      executable: resolved,
      probeHome: probeHome,
      environment: environment,
      timeout: probeTimeout,
    );
  }

  Future<CredentialLease?> _lease(String providerId) async {
    final target = authority;
    if (target == null) return null;
    try {
      return await target.lease(providerId: providerId, sessionId: 'models');
    } on Object {
      // Missing / rejected / transient: leave the catalog empty instead of
      // offering ids the launch could not serve.
      return null;
    }
  }

  /// Writes a shim that prints [lease] in grok's external-auth contract.
  ///
  /// Grok runs `GROK_AUTH_PROVIDER_COMMAND` through `sh -c` and reads only
  /// stdout, so the script must print exactly `{access_token, expires_in}`.
  Future<String> _writeLeaseShim(
    _ResolvedStorage roots,
    String probeHome,
    CredentialLease lease,
  ) async {
    final binDir = roots.fs.pathContext.join(probeHome, 'bin');
    await roots.fs.ensureDir(binDir);
    final path = roots.fs.pathContext.join(
      binDir,
      'teampilot-grok-models-auth',
    );
    final payload = jsonEncode({
      'access_token': lease.accessToken,
      'expires_in': lease.expiresInSeconds(DateTime.now().toUtc()),
    });
    await roots.fs.atomicWrite(path, "#!/bin/sh\nprintf '%s' '$payload'\n");
    _restrict(path, executable: true);
    return path;
  }

  Future<_ResolvedStorage> _resolveStorage() async {
    final fs = _fsOverride;
    final basePath = _basePathOverride;
    if (fs != null && basePath != null) {
      _sync(basePath);
      return _ResolvedStorage(fs: fs, basePath: basePath);
    }
    final home = _storage;
    if (home == null) {
      throw StateError('GrokModelsService needs storage or fs+basePath');
    }
    _sync(home.paths.basePath);
    return _ResolvedStorage(fs: home.fs, basePath: home.paths.basePath);
  }

  void _sync(String basePath) {
    if (_lastBasePath != null && _lastBasePath != basePath) _memory.clear();
    _lastBasePath = basePath;
  }

  bool _isFresh(GrokModelsSnapshot? entry) {
    if (entry == null || entry.modelIds.isEmpty) return false;
    final age = DateTime.now().millisecondsSinceEpoch - entry.fetchedAtMs;
    return age >= 0 && age < cacheTtl.inMilliseconds;
  }

  String _cacheKey(String providerId) {
    final trimmed = providerId.trim();
    return trimmed.isEmpty ? _globalCacheKey : trimmed;
  }

  String _cacheFilePath(_ResolvedStorage roots, String key) => roots.fs
      .pathContext
      .join(roots.basePath, 'cache', 'grok_models', '$key.json');

  Future<GrokModelsSnapshot?> _readDiskCache(
    _ResolvedStorage roots,
    String key,
  ) async {
    final raw = await roots.fs.readString(_cacheFilePath(roots, key));
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return _decodeSnapshot(Map<String, Object?>.from(decoded));
    } on FormatException {
      return null;
    }
  }

  Future<void> _writeDiskCache(
    _ResolvedStorage roots,
    String key,
    GrokModelsSnapshot entry,
  ) async {
    final path = _cacheFilePath(roots, key);
    await roots.fs.ensureDir(roots.fs.pathContext.dirname(path));
    await roots.fs.atomicWrite(
      path,
      jsonEncode({
        'fetchedAtMs': entry.fetchedAtMs,
        'modelIds': entry.modelIds,
        if (entry.defaultModelId.isNotEmpty)
          'defaultModelId': entry.defaultModelId,
        if (entry.names.isNotEmpty) 'names': entry.names,
        if (entry.descriptions.isNotEmpty) 'descriptions': entry.descriptions,
        if (entry.contextWindows.isNotEmpty)
          'contextWindows': entry.contextWindows,
        if (entry.effortOptions.isNotEmpty) 'effortOptions': entry.effortOptions,
        if (entry.configOptions.isNotEmpty)
          'configOptions': [
            for (final option in entry.configOptions) _encodeOption(option),
          ],
      }),
    );
  }

  GrokModelsSnapshot? _decodeSnapshot(Map<String, Object?> json) {
    final rawIds = json['modelIds'];
    final ids = <String>[
      if (rawIds is List)
        for (final id in rawIds)
          if (id?.toString().trim().isNotEmpty == true) id.toString().trim(),
    ];
    if (ids.isEmpty) return null;
    final fetchedAt = (json['fetchedAtMs'] as num?)?.toInt() ?? 0;
    return GrokModelsSnapshot(
      modelIds: List<String>.unmodifiable(ids),
      defaultModelId: json['defaultModelId']?.toString().trim() ?? '',
      names: _stringMap(json['names']),
      descriptions: _stringMap(json['descriptions']),
      contextWindows: {
        if (json['contextWindows'] is Map)
          for (final entry in (json['contextWindows'] as Map).entries)
            if (_positiveInt(entry.value) case final int window)
              entry.key.toString(): window,
      },
      effortOptions: {
        if (json['effortOptions'] is Map)
          for (final entry in (json['effortOptions'] as Map).entries)
            if (entry.value is List)
              entry.key.toString(): [
                for (final value in entry.value as List)
                  if (value?.toString().trim().isNotEmpty == true)
                    value.toString().trim(),
              ],
      },
      configOptions: _decodeOptions(json['configOptions']),
      fetchedAtMs: fetchedAt,
    );
  }

  static Future<GrokModelsSnapshot?> _defaultOpener({
    required String executable,
    required String probeHome,
    required Map<String, String> environment,
    required Duration timeout,
  }) async {
    // An API-key seat authenticates with `XAI_API_KEY`; an OAuth seat only
    // becomes signed in after `authenticate` runs the external auth provider
    // wired into the environment.
    final apiKey = environment[GrokConstants.apiKeyEnvKey]?.trim() ?? '';
    final result = await runAcpSessionProbe(
      executable: executable,
      arguments: const ['agent', 'stdio'],
      environment: environment,
      workingDirectory: probeHome,
      timeout: timeout,
      authenticateMethodId: apiKey.isEmpty
          ? GrokConstants.oauthMethodId
          : null,
    );
    return result == null ? null : GrokModelsSnapshot.fromProbe(result);
  }
}

/// Quotes [path] for grok's `sh -c`, which runs the external auth provider.
String _shCommand(String path) => "sh '${path.replaceAll("'", r"'\''")}'";

/// Best-effort POSIX mode change; a remote flush may not preserve it, which is
/// why the command runs the shim through `sh` instead of relying on the bit.
void _restrict(String path, {bool executable = false}) {
  if (Platform.isWindows) return;
  try {
    if (!File(path).existsSync()) return;
    Process.runSync('chmod', [executable ? '700' : '600', path]);
  } on Object {
    // Best effort.
  }
}

Map<String, Object?> _encodeOption(AcpConfigOptionDescriptor option) => {
  'id': option.id,
  'name': option.name,
  if (option.category != null) 'category': option.category,
  'isBoolean': option.isBoolean,
  if (option.currentValue != null) 'currentValue': option.currentValue,
  if (option.currentBoolean != null) 'currentBoolean': option.currentBoolean,
  if (option.choices.isNotEmpty)
    'choices': [
      for (final choice in option.choices)
        {
          'value': choice.value,
          'name': choice.name,
          if (choice.description != null) 'description': choice.description,
        },
    ],
};

List<AcpConfigOptionDescriptor> _decodeOptions(Object? raw) {
  if (raw is! List) return const [];
  return List<AcpConfigOptionDescriptor>.unmodifiable([
    for (final entry in raw)
      if (entry is Map)
        AcpConfigOptionDescriptor(
          id: entry['id']?.toString() ?? '',
          name: entry['name']?.toString() ?? '',
          category: entry['category']?.toString(),
          isBoolean: entry['isBoolean'] == true,
          currentValue: entry['currentValue']?.toString(),
          currentBoolean: entry['currentBoolean'] is bool
              ? entry['currentBoolean'] as bool
              : null,
          choices: [
            if (entry['choices'] is List)
              for (final choice in entry['choices'] as List)
                if (choice is Map)
                  AcpConfigChoiceDescriptor(
                    value: choice['value']?.toString() ?? '',
                    name: choice['name']?.toString() ?? '',
                    description: choice['description']?.toString(),
                  ),
          ],
        ),
  ].where((option) => option.id.isNotEmpty));
}

Map<String, String> _stringMap(Object? raw) => raw is Map
    ? {
        for (final entry in raw.entries)
          if (entry.value.toString().trim().isNotEmpty)
            entry.key.toString(): entry.value.toString().trim(),
      }
    : const {};

int? _positiveInt(Object? raw) {
  final value = switch (raw) {
    int() => raw,
    num() => raw.toInt(),
    String() => int.tryParse(raw.trim()),
    _ => null,
  };
  return value != null && value > 0 ? value : null;
}

String _safeSegment(String value) {
  final safe = value.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  return safe.isEmpty ? 'provider' : safe;
}

final class _ResolvedStorage {
  const _ResolvedStorage({required this.fs, required this.basePath});

  final AgentWritableFileSystem fs;
  final String basePath;
}

final class _CatalogUpdatesNotifier extends ChangeNotifier {
  void bump() => notifyListeners();
}
