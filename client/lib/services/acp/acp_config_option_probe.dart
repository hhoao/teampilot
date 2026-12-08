import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../utils/logging/logger.dart';
import '../cli/agent_capability_catalog.dart';

/// The agent's own `session/new` answer, as far as the compose surface needs it.
///
/// `configOptions` are the session options the agent advertises (effort,
/// sandbox, …); `modeIds` are the ids in `modes.availableModes`. The two are
/// independent channels: CodeBuddy reports its permission mode as a `mode`
/// config option, while Claude / Qoder report the same thing through `modes`.
/// Both shapes feed the one mode row the compose menu renders.
final class AcpProbeSnapshot {
  const AcpProbeSnapshot({
    this.configOptions = const [],
    this.modeIds = const [],
    this.currentModeId,
  });

  final List<AcpConfigOptionDescriptor> configOptions;
  final List<String> modeIds;
  final String? currentModeId;

  bool get isEmpty => configOptions.isEmpty && modeIds.isEmpty;

  /// The agent's `mode` config option, when it publishes one.
  AcpConfigOptionDescriptor? get modeOption {
    for (final option in configOptions) {
      if (option.category?.trim() == 'mode') return option;
    }
    return null;
  }
}

/// Caches each ACP agent's `session/new` answer for the landing menu.
///
/// Landing runs before a session exists, and ACP only reports `configOptions`
/// and `modes` in the `session/new` answer. This service runs that handshake
/// once per `cli|provider` against a throwaway home, caches the answer (memory
/// + disk, six hours), and hands it to the compose menu.
///
/// No per-agent option list lives here: the descriptors come from the agent's
/// own `session/new` answer. argv and environment default to the package's
/// [AcpCapability] launch entry, with an optional [AcpProbeCapability] override
/// for CLIs whose bare handshake differs. The executable is resolved the same
/// way a real launch resolves it ([AcpCapability.agentExecutable] over the
/// adapter path), so a CLI whose ACP binary is not the CLI itself (Claude)
/// probes the adapter instead of the wrong process. A package that already
/// captured the options (CodeBuddy's model probe) exposes them through
/// [AcpConfigOptionCatalogCapability], which wins over a second handshake.
final class AcpConfigOptionProbeService {
  AcpConfigOptionProbeService({
    required AgentHomeStorage storage,
    required AgentCapabilityCatalog registry,
    this.adapterPathResolver,
    this.cacheTtl = const Duration(hours: 6),
    this.probeTimeout = const Duration(seconds: 20),
  }) : _storage = storage,
       _registry = registry;

  final AgentHomeStorage _storage;
  final AgentCapabilityCatalog _registry;

  /// Stored or discovered absolute ACP adapter path for a CLI, or null.
  ///
  /// Mirrors the launch plan: an absolute path wins; otherwise the package's
  /// [AcpCapability.agentExecutable] resolves the adapter from the CLI path.
  final String Function(AgentId cli)? adapterPathResolver;

  final Duration cacheTtl;
  final Duration probeTimeout;

  final Map<String, _CachedOptions> _memory = {};
  final Map<String, Future<void>> _inFlight = {};
  String? _lastBasePath;

  /// Answer known for [cli] / [providerId], or null when there is nothing to
  /// render (no probe has succeeded yet, or the agent offers no options).
  AcpProbeSnapshot? cached({
    required AgentId cli,
    required String providerId,
  }) {
    final supplied = _registry
        .capability<AcpConfigOptionCatalogCapability>(cli)
        ?.declaredConfigOptions(providerId);
    if (supplied != null) return AcpProbeSnapshot(configOptions: supplied);
    final entry = _memory[_key(cli, providerId)];
    if (entry == null || entry.isEmpty) return null;
    return AcpProbeSnapshot(
      configOptions: entry.options,
      modeIds: entry.modeIds,
      currentModeId: entry.currentModeId,
    );
  }

  /// Probes once per `cli|provider` unless a fresh entry already exists.
  ///
  /// Silent on failure: an agent that needs a login, rejects the handshake, or
  /// is not installed simply leaves the menu with no agent rows.
  Future<void> ensureLoaded({
    required AgentId cli,
    required String providerId,
    String? executable,
    bool forceRefresh = false,
  }) {
    final key = _key(cli, providerId);
    final existing = _inFlight[key];
    if (existing != null) return existing;
    if (!forceRefresh && _isFresh(_memory[key])) return Future.value();
    final task =
        _load(
          key,
          cli: cli,
          providerId: providerId,
          executable: executable,
          forceRefresh: forceRefresh,
        ).whenComplete(() {
          _inFlight.remove(key);
        });
    _inFlight[key] = task;
    return task;
  }

  Future<void> _load(
    String key, {
    required AgentId cli,
    required String providerId,
    String? executable,
    required bool forceRefresh,
  }) async {
    final basePath = _syncBasePath();
    if (basePath == null) return;
    var entry = _memory[key];
    if (entry == null) {
      entry = await _readDiskCache(basePath, key);
      if (entry != null) _memory[key] = entry;
    }
    if (!forceRefresh && _isFresh(entry)) return;

    final capability = _registry.capability<AcpCapability>(cli);
    if (capability == null) return;
    final cliExecutable = executable?.trim() ?? '';
    if (cliExecutable.isEmpty) return;

    // Same resolution a real launch uses: a stored / discovered absolute
    // adapter path wins; otherwise the package maps the CLI to its adapter
    // (Claude runs `claude-agent-acp`, not `claude`).
    final resolver = adapterPathResolver;
    final discovered = resolver == null ? '' : resolver(cli).trim();
    final agentExecutable =
        discovered.contains('/') || discovered.contains(r'\')
        ? discovered
        : capability.agentExecutable(cliExecutable);

    final fs = _storage.fs;
    final probeDir = fs.pathContext.join(
      basePath,
      'tmp',
      'acp-probe',
      _safeSegment(key),
    );
    await fs.ensureDir(probeDir);
    final override = _registry.capability<AcpProbeCapability>(cli);
    final argv =
        override?.probeArgv(agentExecutable) ??
        capability.launchArgCandidates(agentExecutable).first;
    final environment =
        override?.probeEnvironment(
          probeDir: probeDir,
          baseEnv: Platform.environment,
        ) ??
        capability.buildEnvironment(
          sessionToolDir: probeDir,
          workingDirectory: probeDir,
          baseEnv: Platform.environment,
        );
    appLogger.d('[acp-probe] $key start ${argv.join(' ')}');
    final result = await runAcpSessionProbe(
      executable: argv.first,
      arguments: argv.skip(1).toList(growable: false),
      environment: environment,
      workingDirectory: probeDir,
      timeout: probeTimeout,
      authenticateMethodId: capability.authenticateMethodId,
      sessionMeta: capability.sessionNewMeta(environment),
    );
    if (result == null) {
      appLogger.d('[acp-probe] $key no answer (login required or unsupported)');
      return;
    }
    appLogger.d(
      '[acp-probe] $key options=${result.configOptions.map((o) => o.id).join(',')} '
      'modes=${result.modeIds.join(',')}',
    );
    final fetched = _CachedOptions(
      fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
      options: result.configOptions,
      modeIds: result.modeIds,
      currentModeId: result.currentModeId,
    );
    _memory[key] = fetched;
    try {
      await _writeDiskCache(basePath, key, fetched);
    } on Object {
      // Memory is already populated; a disk failure must not hide the answer.
    }
  }

  String? _syncBasePath() {
    final basePath = _storage.rootPath;
    if (basePath.trim().isEmpty) return null;
    if (_lastBasePath != null && _lastBasePath != basePath) _memory.clear();
    _lastBasePath = basePath;
    return basePath;
  }

  /// Whether [entry] is still worth trusting.
  ///
  /// An empty answer counts: an agent that reports no config options should
  /// not spawn a probe on every landing visit. Only a missing entry (no probe
  /// has succeeded yet) is stale.
  bool _isFresh(_CachedOptions? entry) {
    if (entry == null) return false;
    final age = DateTime.now().millisecondsSinceEpoch - entry.fetchedAtMs;
    return age >= 0 && age < cacheTtl.inMilliseconds;
  }

  String _cachePath(String basePath, String key) => _storage.fs.pathContext
      .join(basePath, 'cache', 'acp_config_options', '$key.json');

  Future<_CachedOptions?> _readDiskCache(String basePath, String key) async {
    final raw = await _storage.fs.readString(_cachePath(basePath, key));
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return _CachedOptions.fromJson(Map<String, Object?>.from(decoded));
    } on FormatException {
      return null;
    }
  }

  Future<void> _writeDiskCache(
    String basePath,
    String key,
    _CachedOptions entry,
  ) async {
    final path = _cachePath(basePath, key);
    await _storage.fs.ensureDir(_storage.fs.pathContext.dirname(path));
    await _storage.fs.atomicWrite(path, jsonEncode(entry.toJson()));
  }

  static String _key(AgentId cli, String providerId) {
    final provider = providerId.trim();
    return '${cli.value}_${_safeSegment(provider.isEmpty ? '_default' : provider)}';
  }
}

final class _CachedOptions {
  const _CachedOptions({
    required this.fetchedAtMs,
    required this.options,
    this.modeIds = const [],
    this.currentModeId,
  });

  final int fetchedAtMs;
  final List<AcpConfigOptionDescriptor> options;
  final List<String> modeIds;
  final String? currentModeId;

  bool get isEmpty => options.isEmpty && modeIds.isEmpty;

  Map<String, Object?> toJson() => {
    'fetchedAtMs': fetchedAtMs,
    if (modeIds.isNotEmpty) 'modeIds': modeIds,
    if (currentModeId != null) 'currentModeId': currentModeId,
    'options': [
      for (final option in options)
        {
          'id': option.id,
          'name': option.name,
          if (option.category != null) 'category': option.category,
          'isBoolean': option.isBoolean,
          if (option.currentValue != null) 'currentValue': option.currentValue,
          if (option.currentBoolean != null)
            'currentBoolean': option.currentBoolean,
          if (option.choices.isNotEmpty)
            'choices': [
              for (final choice in option.choices)
                {
                  'value': choice.value,
                  'name': choice.name,
                  if (choice.description != null)
                    'description': choice.description,
                },
            ],
        },
    ],
  };

  factory _CachedOptions.fromJson(Map<String, Object?> json) {
    final raw = json['options'];
    final rawModes = json['modeIds'];
    return _CachedOptions(
      fetchedAtMs: (json['fetchedAtMs'] as num?)?.toInt() ?? 0,
      modeIds: [
        if (rawModes is List)
          for (final id in rawModes)
            if (id != null && id.toString().trim().isNotEmpty)
              id.toString().trim(),
      ],
      currentModeId: json['currentModeId']?.toString(),
      options: [
        if (raw is List)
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
      ].where((option) => option.id.isNotEmpty).toList(growable: false),
    );
  }
}

String _safeSegment(String value) {
  final safe = value.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  return safe.isEmpty ? 'default' : safe;
}
