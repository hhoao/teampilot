import 'dart:io' show Platform;

import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show PathAddressing, PathDialect, PathProjection;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Semantic launch inputs shared by CLI argument capabilities and launch
/// boundaries.
final class CliLaunchContext {
  const CliLaunchContext({
    required this.team,
    required this.member,
    this.launchSecurityPolicy = LaunchSecurityPolicy.fullAccess,
    this.sessionTeam,
    this.workingDirectory,
    this.additionalDirectories = const [],
    this.fixedSessionId,
    this.resumeSessionId,
    this.settingsPath,
    this.appendSystemPromptFile,
    PathDialect? dialect,
    PathAddressing? addressing,
    this.nativeAgentTeam,
    this.isSimpleSynthetic = false,
  }) : _dialect = dialect,
       _addressing = addressing;

  final TeamProfile team;
  final TeamMemberConfig member;
  final LaunchSecurityPolicy launchSecurityPolicy;
  final String? sessionTeam;
  final String? workingDirectory;
  final List<String> additionalDirectories;
  final String? fixedSessionId;
  final String? resumeSessionId;
  final String? settingsPath;
  final String? appendSystemPromptFile;

  final PathDialect? _dialect;
  final PathAddressing? _addressing;

  /// How the child process spells paths.
  ///
  /// Unset means the host's own spelling: a local CLI is a native process, so
  /// its dialect matches the platform. Callers that launch through a wrapper
  /// (`wsl.exe`, Git Bash) state theirs explicitly.
  PathDialect get dialect =>
      _dialect ??
      (Platform.isWindows ? PathDialect.windows : PathDialect.posix);

  /// The plane [workingDirectory] and [additionalDirectories] are written for.
  ///
  /// Unset falls back to the plane implied by [dialect]: only a POSIX dialect
  /// addresses a POSIX plane; every Windows-side dialect (`windows`, `msys`,
  /// `wsl`) addresses the Windows plane.
  PathAddressing get addressing =>
      _addressing ??
      (dialect == PathDialect.posix
          ? PathAddressing.posix
          : PathAddressing.windows);

  /// When set, forces Claude `--team-name` / `--agent-name` / `--agent-id`.
  ///
  /// Personal/simple builds a 1-member synthetic [TeamMode.native] profile for
  /// argv plumbing; callers must pass `false` so Claude does not enter agent
  /// "manual mode" (multi-call loops). `null` keeps legacy derive: on when
  /// [team] is not mixed.
  final bool? nativeAgentTeam;

  /// True only for the synthetic one-member profile used by Simple launches.
  /// This is a launch-boundary fact, not a Claude team flag override.
  final bool isSimpleSynthetic;

  String get teamName => sessionTeam ?? team.name.trim();

  String get memberDisplayName => member.name.trim();

  /// CLI roster / `--agent-name` key ([TeamMemberConfig.id]).
  String get memberCliId => member.id.trim();

  /// Whether Claude native agent-team flags should be emitted.
  bool get usesNativeAgentTeam =>
      nativeAgentTeam ?? team.teamMode != TeamMode.mixed;

  CliLaunchContext copyWith({
    TeamProfile? team,
    TeamMemberConfig? member,
    LaunchSecurityPolicy? launchSecurityPolicy,
    String? sessionTeam,
    String? workingDirectory,
    List<String>? additionalDirectories,
    String? fixedSessionId,
    String? resumeSessionId,
    String? settingsPath,
    String? appendSystemPromptFile,
    PathDialect? dialect,
    PathAddressing? addressing,
    bool? nativeAgentTeam,
    bool? isSimpleSynthetic,
  }) {
    return CliLaunchContext(
      team: team ?? this.team,
      member: member ?? this.member,
      launchSecurityPolicy: launchSecurityPolicy ?? this.launchSecurityPolicy,
      sessionTeam: sessionTeam ?? this.sessionTeam,
      workingDirectory: workingDirectory ?? this.workingDirectory,
      additionalDirectories:
          additionalDirectories ?? this.additionalDirectories,
      fixedSessionId: fixedSessionId ?? this.fixedSessionId,
      resumeSessionId: resumeSessionId ?? this.resumeSessionId,
      settingsPath: settingsPath ?? this.settingsPath,
      appendSystemPromptFile:
          appendSystemPromptFile ?? this.appendSystemPromptFile,
      dialect: dialect ?? _dialect,
      addressing: addressing ?? _addressing,
      nativeAgentTeam: nativeAgentTeam ?? this.nativeAgentTeam,
      isSimpleSynthetic: isSimpleSynthetic ?? this.isSimpleSynthetic,
    );
  }
}

/// Spells [path], written on the [addressing] plane, for a [dialect] process.
///
/// There is deliberately no "leave it alone when conversion fails" branch: a
/// path that cannot be expressed in the target dialect is a caller bug, and
/// passing the wrong spelling through is how Git Bash silently receives
/// `C:\...`. Conversion lives in [PathProjection].
String spellPathForProcess(
  String path, {
  required PathAddressing addressing,
  required PathDialect dialect,
}) => PathProjection.spell(path, addressing: addressing, dialect: dialect);

/// `C:\x` → `/mnt/c/x`, `\\wsl$\Ubuntu\home` → `/home`.
///
/// Conversion lives in [PathProjection] so there is exactly one implementation
/// of the WSL spelling in the codebase.
String? windowsPathToWsl(String path) => PathProjection.windowsToWsl(path);
