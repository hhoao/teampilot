import 'package:teampilot_common/agent_id.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:teampilot/models/agent_identity.dart';

import '../models/cli_binary_kind.dart';
import '../models/session_preferences.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../repositories/session_preferences_repository.dart';
import '../services/cli/cli_executable_resolver.dart';

class SessionPreferencesState extends Equatable {
  SessionPreferencesState({
    SessionPreferences? preferences,
    this.isLoading = true,
    this.locatedExecutablesRevision = 0,
  }) : preferences = preferences ?? SessionPreferences();

  final SessionPreferences preferences;
  final bool isLoading;

  /// Bumped when startup PATH discovery merges new CLI locations so settings
  /// rows can hide install actions once an executable is known.
  final int locatedExecutablesRevision;

  SessionPreferencesState copyWith({
    SessionPreferences? preferences,
    bool? isLoading,
    int? locatedExecutablesRevision,
  }) {
    return SessionPreferencesState(
      preferences: preferences ?? this.preferences,
      isLoading: isLoading ?? this.isLoading,
      locatedExecutablesRevision:
          locatedExecutablesRevision ?? this.locatedExecutablesRevision,
    );
  }

  @override
  List<Object?> get props => [
    preferences,
    isLoading,
    locatedExecutablesRevision,
  ];
}

class SessionPreferencesCubit extends Cubit<SessionPreferencesState> {
  SessionPreferencesCubit({
    required SessionPreferencesRepository repository,
    Map<AgentId, String> locatedExecutables = const {},
    Map<AgentId, String> locatedAcpAdapters = const {},
    Map<String, String> locatedToolchains = const {},
    required AgentCapabilityCatalog cliToolRegistry,
    CliSpawnPath spawnPath = CliSpawnPath.platform,
  }) : _repository = repository,
       _locatedExecutables = _normalizeLocatedExecutables(locatedExecutables),
       _locatedAcpAdapters = _normalizeLocatedAcpAdapters(locatedAcpAdapters),
       _locatedToolchains = _normalizeLocatedToolchains(locatedToolchains),
       _cliToolRegistry = cliToolRegistry,
       _spawnPath = spawnPath,
       super(SessionPreferencesState());

  final SessionPreferencesRepository _repository;
  final Map<String, String> _locatedExecutables;
  final Map<String, String> _locatedAcpAdapters;
  final Map<String, String> _locatedToolchains;
  final AgentCapabilityCatalog _cliToolRegistry;
  final CliSpawnPath _spawnPath;
  final Map<(String, CliBinaryKind), String> _installedVersions = {};
  final Map<(String, CliBinaryKind), String> _latestVersions = {};
  var _localDiscoveryCompleted = false;

  /// True once startup local CLI / adapter discovery has finished.
  ///
  /// Before this flips, an empty discovery result means "not looked yet", not
  /// "missing", so the landing launch gate must not block on it. Android never
  /// runs local discovery, so the gate stays disabled there.
  bool get localDiscoveryCompleted => _localDiscoveryCompleted;

  /// Marks startup local discovery as finished (bumps the revision once).
  void markLocalDiscoveryCompleted() {
    if (_localDiscoveryCompleted) return;
    _localDiscoveryCompleted = true;
    emit(
      state.copyWith(
        locatedExecutablesRevision: state.locatedExecutablesRevision + 1,
      ),
    );
  }

  /// Merges startup PATH discovery; user-configured paths always win.
  void mergeLocatedExecutables(Map<AgentId, String> discovered) {
    var changed = false;
    for (final entry in discovered.entries) {
      final path = entry.value.trim();
      if (path.isEmpty || _userExecutableFor(entry.key).isNotEmpty) continue;
      if (_locatedExecutables[entry.key.value] == path) continue;
      _locatedExecutables[entry.key.value] = path;
      changed = true;
    }
    if (changed) {
      emit(
        state.copyWith(
          locatedExecutablesRevision: state.locatedExecutablesRevision + 1,
        ),
      );
    }
  }

  /// Absolute path found at startup for [cli], if any (ignores bare command names).
  String discoveredExecutablePath(AgentId cli) =>
      _locatedExecutables[cli.value]?.trim() ?? '';

  /// Merges startup ACP adapter discovery (absolute paths only).
  void mergeLocatedAcpAdapters(Map<AgentId, String> discovered) {
    var changed = false;
    for (final entry in discovered.entries) {
      final path = entry.value.trim();
      if (path.isEmpty || !_looksLikeAbsolutePath(path)) continue;
      if (configuredAcpAdapterPath(entry.key).isNotEmpty) continue;
      if (_locatedAcpAdapters[entry.key.value] == path) continue;
      _locatedAcpAdapters[entry.key.value] = path;
      changed = true;
    }
    if (changed) {
      emit(
        state.copyWith(
          locatedExecutablesRevision: state.locatedExecutablesRevision + 1,
        ),
      );
    }
  }

  /// Absolute path found at startup for the ACP adapter of [cli], if any.
  String discoveredAcpAdapterPath(AgentId cli) =>
      _locatedAcpAdapters[cli.value]?.trim() ?? '';

  /// User-stored ACP adapter path for [cli], or empty.
  String configuredAcpAdapterPath(AgentId cli) =>
      state.preferences.acpAdapterPathFor(cli.value);

  Future<void> setAcpAdapterPathFor(AgentId cli, String value) {
    final next = Map<String, String>.of(state.preferences.acpAdapterPaths);
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      next.remove(cli.value);
    } else {
      next[cli.value] = trimmed;
    }
    return _save(state.preferences.copyWith(acpAdapterPaths: next));
  }

  String resolveAcpAdapterPath(AgentId cli) {
    final stored = configuredAcpAdapterPath(cli);
    if (stored.isNotEmpty) return stored;
    return discoveredAcpAdapterPath(cli);
  }

  /// True when [cli] has a stored or discovered absolute ACP adapter path.
  bool hasKnownAcpAdapter(AgentId cli) {
    if (_looksLikeAbsolutePath(configuredAcpAdapterPath(cli))) return true;
    return _looksLikeAbsolutePath(discoveredAcpAdapterPath(cli));
  }

  void mergeBinaryVersion({
    required AgentId cli,
    required CliBinaryKind kind,
    String? installed,
    String? latest,
  }) {
    final key = (cli.value, kind);
    var changed = false;
    if (installed != null && _installedVersions[key] != installed) {
      _installedVersions[key] = installed;
      changed = true;
    }
    if (latest != null && _latestVersions[key] != latest) {
      _latestVersions[key] = latest;
      changed = true;
    }
    if (changed) {
      emit(
        state.copyWith(
          locatedExecutablesRevision: state.locatedExecutablesRevision + 1,
        ),
      );
    }
  }

  String? installedVersion(AgentId cli, CliBinaryKind kind) =>
      _installedVersions[(cli.value, kind)];

  String? latestVersion(AgentId cli, CliBinaryKind kind) =>
      _latestVersions[(cli.value, kind)];

  bool acpDefaultFor(AgentId cli) => state.preferences.acpDefaultFor(cli);

  Future<void> setAcpDefaultFor(AgentId cli, bool value) =>
      _save(state.preferences.withAcpDefault(cli, value));

  /// Merges startup PATH discovery for toolchain tools; user paths always win.
  void mergeLocatedToolchains(Map<String, String> discovered) {
    var changed = false;
    for (final entry in discovered.entries) {
      final path = entry.value.trim();
      if (path.isEmpty || toolchainPath(entry.key).isNotEmpty) continue;
      if (_locatedToolchains[entry.key] == path) continue;
      _locatedToolchains[entry.key] = path;
      changed = true;
    }
    if (changed) {
      emit(
        state.copyWith(
          locatedExecutablesRevision: state.locatedExecutablesRevision + 1,
        ),
      );
    }
  }

  /// Absolute path found at startup for toolchain [toolId], if any.
  String discoveredToolchainPath(String toolId) =>
      _locatedToolchains[toolId]?.trim() ?? '';

  Future<void> load() async {
    emit(state.copyWith(isLoading: true));
    final prefs = await _repository.load();
    emit(state.copyWith(preferences: prefs, isLoading: false));
  }

  Future<void> _save(SessionPreferences preferences) async {
    emit(state.copyWith(preferences: preferences));
    await _repository.save(preferences);
  }

  Future<void> setCliExecutablePathFor(AgentId cli, String value) {
    final pathKey =
        _cliToolRegistry
            .capability<CliExecutableCapability>(cli)
            ?.preferencesPathKey ??
        cli.value;
    final next = Map<String, String>.of(state.preferences.cliExecutablePaths);
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      next.remove(pathKey);
    } else {
      next[pathKey] = trimmed;
    }
    return _save(state.preferences.copyWith(cliExecutablePaths: next));
  }

  /// Persists several CLI executable paths in a single preferences write.
  ///
  /// Empty values are skipped (existing entries are left unchanged).
  Future<void> setCliExecutablePaths(Map<AgentId, String> paths) {
    if (paths.isEmpty) return Future.value();
    final next = Map<String, String>.of(state.preferences.cliExecutablePaths);
    var changed = false;
    for (final entry in paths.entries) {
      final trimmed = entry.value.trim();
      if (trimmed.isEmpty) continue;
      final pathKey =
          _cliToolRegistry
              .capability<CliExecutableCapability>(entry.key)
              ?.preferencesPathKey ??
          entry.key.value;
      if (next[pathKey] == trimmed) continue;
      next[pathKey] = trimmed;
      changed = true;
    }
    if (!changed) return Future.value();
    return _save(state.preferences.copyWith(cliExecutablePaths: next));
  }

  /// Returns the stored toolchain executable path for [toolId], or empty.
  String toolchainPath(String toolId) =>
      state.preferences.toolchainPaths[toolId]?.trim() ?? '';

  /// Persists a toolchain executable path keyed by [toolId].
  Future<void> setToolchainPath(String toolId, String path) {
    final next = Map<String, String>.of(state.preferences.toolchainPaths);
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      next.remove(toolId);
    } else {
      next[toolId] = trimmed;
    }
    return _save(state.preferences.copyWith(toolchainPaths: next));
  }

  /// Returns the resolved executable string for a toolchain tool.
  ///
  /// Checks the user-configured [toolchainPath] first, then startup discovery,
  /// then [fallback] (typically the bare command name for PATH lookup).
  String resolveToolchainExecutable(String toolId, String fallback) {
    final configured = toolchainPath(toolId);
    if (configured.isNotEmpty) return configured;
    final located = _locatedToolchains[toolId];
    if (located != null && located.isNotEmpty) return located;
    return fallback;
  }

  Future<void> setDefaultSshWorkingDirectory(String value) {
    return _save(
      state.preferences.copyWith(defaultSshWorkingDirectory: value.trim()),
    );
  }

  Future<void> setSshUseLoginShell(bool value) {
    return _save(state.preferences.copyWith(sshUseLoginShell: value));
  }

  Future<void> setDefaultTerminalShellPath(String value) {
    return _save(
      state.preferences.copyWith(defaultTerminalShellPath: value.trim()),
    );
  }

  Future<void> setAutoLaunchAllMembersOnConnect(bool value) {
    return _save(
      state.preferences.copyWith(autoLaunchAllMembersOnConnect: value),
    );
  }

  Future<void> setReclaimIdleTerminals(bool value) {
    return _save(state.preferences.copyWith(reclaimIdleTerminals: value));
  }

  Future<void> setReclaimIdleTerminalAfterMinutes(int minutes) {
    final clamped = minutes.clamp(1, 120);
    return _save(
      state.preferences.copyWith(reclaimIdleTerminalAfterSeconds: clamped * 60),
    );
  }

  Future<void> setGitAutoFetchEnabled(bool value) {
    return _save(state.preferences.copyWith(gitAutoFetchEnabled: value));
  }

  Future<void> setGitChangesHorizontalScrollEnabled(bool value) {
    return _save(
      state.preferences.copyWith(gitChangesHorizontalScrollEnabled: value),
    );
  }

  Future<void> setGitAutoFetchIntervalMinutes(int minutes) {
    final clamped = minutes.clamp(1, 60);
    return _save(
      state.preferences.copyWith(gitAutoFetchIntervalMinutes: clamped),
    );
  }

  Future<void> setScopeSessionsToSelectedTeam(bool value) {
    return _save(
      state.preferences.copyWith(scopeSessionsToSelectedTeam: value),
    );
  }

  Future<void> setTerminalScrollbackLines(int value) {
    final clamped = value.clamp(1000, 200000);
    return _save(state.preferences.copyWith(terminalScrollbackLines: clamped));
  }

  Future<void> setTerminalLinkClickOpensInApp(bool value) {
    return _save(
      state.preferences.copyWith(terminalLinkClickOpensInApp: value),
    );
  }

  Future<void> setNotifyOnSessionIdle(bool value) {
    return _save(state.preferences.copyWith(notifyOnSessionIdle: value));
  }

  Future<void> setOpenExistingSessionStartsTerminal(bool value) {
    return _save(
      state.preferences.copyWith(openExistingSessionStartsTerminal: value),
    );
  }

  Future<void> setChatSubmitSwitchesToTerminal(bool value) {
    return _save(
      state.preferences.copyWith(chatSubmitSwitchesToTerminal: value),
    );
  }

  Future<void> setAcpPermissionDefault(LaunchSecurityPolicy value) {
    return _save(state.preferences.copyWith(acpPermissionDefault: value));
  }

  /// The single decision for "which binary runs for [cli]".
  ///
  /// Precedence and vendor-layout knowledge live in [CliExecutableResolver];
  /// callers that spawn must use the returned path (or report
  /// [CliExecutableResolution.isResolved] is false) instead of building a
  /// command name themselves.
  CliExecutableResolution resolveLaunch([AgentId cli = kDefaultAgentId]) =>
      _executableResolver.resolve(cli);

  /// Returns the executable string to invoke for [cli].
  ///
  /// Falls back to a bare command name when nothing is configured or
  /// discovered; the spawn boundary turns that into an absolute path or a
  /// typed [CliExecutableNotFoundException].
  String resolveExecutable([AgentId cli = kDefaultAgentId]) =>
      resolveLaunch(cli).executable;

  CliExecutableResolver get _executableResolver =>
      _executableResolverCache ??= CliExecutableResolver(
        registry: _cliToolRegistry,
        userPathFor: _userExecutableFor,
        discoveredPathFor: (cli) =>
            _locatedExecutables[cli.value]?.trim() ?? '',
        spawnPath: _spawnPath,
      );

  CliExecutableResolver? _executableResolverCache;

  String _userExecutableFor(AgentId cli) {
    final pathKey =
        _cliToolRegistry
            .capability<CliExecutableCapability>(cli)
            ?.preferencesPathKey ??
        cli.value;
    return state.preferences.cliExecutablePathFor(pathKey);
  }

  /// User-configured absolute path for [cli], or empty.
  String configuredExecutablePath(AgentId cli) => _userExecutableFor(cli);

  /// True when [cli] has a configured or discovered absolute executable path.
  ///
  /// Launch-time well-known probes (e.g. OpenCode `~/.opencode/bin`) must
  /// not hide the install button: those paths are not configured or
  /// discovered, and `File.existsSync` on the host is not hermetic.
  bool hasKnownCliExecutable(AgentId cli) {
    if (configuredExecutablePath(cli).trim().isNotEmpty) return true;
    return discoveredExecutablePath(cli).trim().isNotEmpty;
  }

  /// True when [toolId] has a configured or discovered executable path.
  bool hasKnownToolchainExecutable(String toolId, String fallback) {
    if (toolchainPath(toolId).trim().isNotEmpty) return true;
    if (discoveredToolchainPath(toolId).trim().isNotEmpty) return true;
    return _looksLikeAbsolutePath(resolveToolchainExecutable(toolId, fallback));
  }

  static bool _looksLikeAbsolutePath(String value) {
    return value.contains('/') || value.contains(r'\');
  }

  static Map<String, String> _normalizeLocatedExecutables(
    Map<AgentId, String> locatedExecutables,
  ) {
    final normalized = <String, String>{};
    for (final entry in locatedExecutables.entries) {
      final value = entry.value.trim();
      if (value.isNotEmpty) normalized[entry.key.value] = value;
    }
    return normalized;
  }

  static Map<String, String> _normalizeLocatedAcpAdapters(
    Map<AgentId, String> locatedAcpAdapters,
  ) {
    final normalized = <String, String>{};
    for (final entry in locatedAcpAdapters.entries) {
      final value = entry.value.trim();
      if (value.isNotEmpty && _looksLikeAbsolutePath(value)) {
        normalized[entry.key.value] = value;
      }
    }
    return normalized;
  }

  static Map<String, String> _normalizeLocatedToolchains(
    Map<String, String> locatedToolchains,
  ) {
    final normalized = <String, String>{};
    for (final entry in locatedToolchains.entries) {
      final value = entry.value.trim();
      if (value.isNotEmpty) normalized[entry.key] = value;
    }
    return normalized;
  }
}
