import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/foundation.dart';

/// Snapshot of compose-landing choices used to create a new session.
@immutable
class LandingLaunchContext {
  static const Object _unset = Object();

  const LandingLaunchContext({
    required this.isPersonal,
    bool generateLaunch = false,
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
    this.acp = false,
    this.autoCreateWorktree = false,
  }) : generateLaunch = !isPersonal && generateLaunch;

  /// True when launching Simple (unteamed) mode — empty [sessionTeam].
  final bool isPersonal;

  /// True when Landing submits into the AI team-generation flow (team mode only).
  final bool generateLaunch;

  /// Active preset when [isPersonal] is true.
  final String? presetId;

  /// Selected team when [isPersonal] is false.
  final String? teamId;

  /// Workspace folder (git project root) for the new session.
  final String? projectFolderPath;

  /// Expert Hub member key when [isPersonal] is true (Simple mode).
  final String? expertKey;

  /// Launch cwd: the selected worktree path under [projectFolderPath].
  final String? workingDirectoryPath;

  /// Custom Simple launch CLI when [isPersonal] is true and no [presetId].
  final AgentId? cli;

  /// Custom Simple launch provider id.
  final String? provider;

  /// Custom Simple launch model id.
  final String? model;

  /// Custom Simple launch effort tier.
  final String? effort;

  /// ACP session mode picked on landing before `session/new` exists.
  ///
  /// Resolved against the agent's advertised modes once the session opens and
  /// dropped when absent, so a stale id never blocks the launch.
  final String? acpMode;

  /// Session config options picked on landing, keyed by option id.
  ///
  /// Values are the wire value for a select and `'true'`/`'false'` for a
  /// boolean. Applied after `session/new` and dropped when the agent does not
  /// advertise the option.
  final Map<String, String> acpConfig;

  /// Start this personal Claude session as ACP chat. Seeded from CLI settings
  /// at submit time; not persisted with the landing draft.
  final bool acp;

  /// Armed so the next landing submit creates a git worktree.
  final bool autoCreateWorktree;

  LandingLaunchContext copyWith({
    bool? isPersonal,
    bool? generateLaunch,
    Object? presetId = _unset,
    Object? teamId = _unset,
    Object? projectFolderPath = _unset,
    Object? expertKey = _unset,
    Object? workingDirectoryPath = _unset,
    Object? cli = _unset,
    Object? provider = _unset,
    Object? model = _unset,
    Object? effort = _unset,
    Object? acpMode = _unset,
    Map<String, String>? acpConfig,
    bool? acp,
    bool? autoCreateWorktree,
  }) {
    final nextPersonal = isPersonal ?? this.isPersonal;
    return LandingLaunchContext(
      isPersonal: nextPersonal,
      generateLaunch: !nextPersonal && (generateLaunch ?? this.generateLaunch),
      presetId: presetId == _unset ? this.presetId : presetId as String?,
      teamId: teamId == _unset ? this.teamId : teamId as String?,
      projectFolderPath: projectFolderPath == _unset
          ? this.projectFolderPath
          : projectFolderPath as String?,
      expertKey: expertKey == _unset ? this.expertKey : expertKey as String?,
      workingDirectoryPath: workingDirectoryPath == _unset
          ? this.workingDirectoryPath
          : workingDirectoryPath as String?,
      cli: cli == _unset ? this.cli : cli as AgentId?,
      provider: provider == _unset ? this.provider : provider as String?,
      model: model == _unset ? this.model : model as String?,
      effort: effort == _unset ? this.effort : effort as String?,
      acpMode: acpMode == _unset ? this.acpMode : acpMode as String?,
      acpConfig: acpConfig ?? this.acpConfig,
      acp: acp ?? this.acp,
      autoCreateWorktree: autoCreateWorktree ?? this.autoCreateWorktree,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LandingLaunchContext &&
          isPersonal == other.isPersonal &&
          generateLaunch == other.generateLaunch &&
          presetId == other.presetId &&
          teamId == other.teamId &&
          projectFolderPath == other.projectFolderPath &&
          expertKey == other.expertKey &&
          workingDirectoryPath == other.workingDirectoryPath &&
          cli == other.cli &&
          provider == other.provider &&
          model == other.model &&
          effort == other.effort &&
          acpMode == other.acpMode &&
          mapEquals(acpConfig, other.acpConfig) &&
          acp == other.acp &&
          autoCreateWorktree == other.autoCreateWorktree;

  @override
  int get hashCode => Object.hash(
    isPersonal,
    generateLaunch,
    presetId,
    teamId,
    projectFolderPath,
    expertKey,
    workingDirectoryPath,
    cli,
    provider,
    model,
    effort,
    acpMode,
    Object.hashAll(acpConfig.entries.map((e) => Object.hash(e.key, e.value))),
    acp,
    autoCreateWorktree,
  );
}
