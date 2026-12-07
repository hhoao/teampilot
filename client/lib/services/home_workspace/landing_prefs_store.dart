import 'dart:convert';

import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/models/agent_identity.dart';

import '../io/filesystem.dart';
import '../storage/home_storage.dart';

/// Per-workspace compose landing preferences.
class LandingPrefs {
  const LandingPrefs({
    this.isPersonal = true,
    this.generateLaunch = false,
    this.autoCreateWorktree = false,
    this.presetId,
    this.teamId,
    this.projectFolderPath,
    this.expertKey,
    this.workingDirectoryPath,
    this.cli,
    this.provider,
    this.model,
    this.effort,
    this.acpMode,
    this.acpConfig = const {},
  });

  final bool isPersonal;

  /// True when the landing submit enters the AI team-generation flow.
  final bool generateLaunch;

  /// Armed so the next landing submit creates a git worktree.
  final bool autoCreateWorktree;

  final String? presetId;
  final String? teamId;
  final String? projectFolderPath;
  final String? expertKey;
  final String? workingDirectoryPath;
  final AgentId? cli;
  final String? provider;
  final String? model;
  final String? effort;

  /// ACP session mode picked before `session/new` exists.
  final String? acpMode;

  /// ACP session config options picked before `session/new` exists.
  final Map<String, String> acpConfig;

  Map<String, Object?> toJson() => {
    'isPersonal': isPersonal,
    if (generateLaunch) 'generateLaunch': generateLaunch,
    if (autoCreateWorktree) 'autoCreateWorktree': true,
    if (presetId != null && presetId!.isNotEmpty) 'presetId': presetId,
    if (teamId != null && teamId!.isNotEmpty) 'teamId': teamId,
    if (projectFolderPath != null && projectFolderPath!.isNotEmpty)
      'projectFolderPath': projectFolderPath,
    if (expertKey != null && expertKey!.isNotEmpty) 'expertKey': expertKey,
    if (workingDirectoryPath != null && workingDirectoryPath!.isNotEmpty)
      'workingDirectoryPath': workingDirectoryPath,
    if (cli != null) 'cli': cli!.value,
    if (provider != null && provider!.isNotEmpty) 'provider': provider,
    if (model != null && model!.isNotEmpty) 'model': model,
    if (effort != null && effort!.isNotEmpty) 'effort': effort,
    if (acpMode != null && acpMode!.isNotEmpty) 'acpMode': acpMode,
    if (acpConfig.isNotEmpty) 'acpConfig': acpConfig,
  };
}

Map<String, String> _stringMap(Object? raw) {
  if (raw is! Map) return const {};
  return {
    for (final entry in raw.entries)
      if (entry.value != null && '${entry.key}'.trim().isNotEmpty)
        '${entry.key}'.trim(): '${entry.value}',
  };
}

/// Persists landing mode/selection at `ui/workspace-launch-prefs.json`.
class LandingPrefsStore {
  LandingPrefsStore({
    required HomeStorage storage,
    Filesystem? fs,
    String? pathOverride,
  }) : _storage = storage,
       _fsOverride = fs,
       _pathOverride = pathOverride;

  final HomeStorage _storage;
  final Filesystem? _fsOverride;
  final String? _pathOverride;

  Filesystem get _fs => _fsOverride ?? _storage.fs;
  String get _path =>
      _pathOverride ?? _storage.paths.homeWorkspaceWorkspaceLaunchPrefsJson;

  Future<Map<String, LandingPrefs>> _loadAll() async {
    try {
      final text = await _fs.readString(_path);
      if (text == null || text.isEmpty) return {};
      final root = (jsonDecode(text) as Map).cast<String, Object?>();
      final out = <String, LandingPrefs>{};
      for (final entry in root.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        final m = value.cast<String, Object?>();
        out[entry.key] = LandingPrefs(
          isPersonal: m['isPersonal'] as bool? ?? true,
          generateLaunch: m['generateLaunch'] as bool? ?? false,
          autoCreateWorktree: m['autoCreateWorktree'] as bool? ?? false,
          presetId: m['presetId'] as String?,
          teamId: m['teamId'] as String?,
          projectFolderPath: m['projectFolderPath'] as String?,
          expertKey: m['expertKey'] as String?,
          workingDirectoryPath: m['workingDirectoryPath'] as String?,
          cli: m['cli'] != null
              ? decodeAgentId(m['cli'], fallback: kDefaultAgentId.value)
              : null,
          provider: m['provider'] as String?,
          model: m['model'] as String?,
          effort: m['effort'] as String?,
          acpMode: m['acpMode'] as String?,
          acpConfig: _stringMap(m['acpConfig']),
        );
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<LandingPrefs?> prefsFor(String workspaceId) async =>
      (await _loadAll())[workspaceId];

  Future<void> save(String workspaceId, LandingPrefs pref) async {
    final all = await _loadAll();
    all[workspaceId] = pref;
    final ctx = _fs.pathContext;
    await _fs.ensureDir(ctx.dirname(_path));
    await _fs.atomicWrite(
      _path,
      jsonEncode({for (final e in all.entries) e.key: e.value.toJson()}),
    );
  }
}
