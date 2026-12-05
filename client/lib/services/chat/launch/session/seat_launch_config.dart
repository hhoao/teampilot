import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Config-provisioning result for one seat launch.
///
/// Carries the environment and resume ids produced by staging; executable and
/// argv live in the [TuiLaunchCommand] built at the seat boundary. This is not
/// the kernel `LaunchPlan`.
class SeatLaunchConfig {
  const SeatLaunchConfig({
    required this.env,
    required this.resume,
    required this.taskId,
    required this.cliTeamName,
    required this.memberConfigDir,
    required this.resolvedRoots,
    this.createSessionId,
    this.resumeSessionId,
    this.nativeSessionIdToPersist,
    this.toolValue,
    this.warnings = const [],
  });

  final Map<String, String> env;

  /// Whether this launch resumes an existing native session
  /// (`resumeSessionId != null`).
  final bool resume;

  /// Member [SessionMemberBinding.taskId] — our session/member UUID.
  final String taskId;

  /// Native id to pin when **creating** a fresh session (`clientPinned` CLIs'
  /// `--session-id`). `null` when resuming or when the CLI cannot be told an id.
  final String? createSessionId;

  /// Native id to **resume** (CLI-specific resume flag). `null` for a fresh
  /// session. See `docs/session-resume-architecture.md`.
  final String? resumeSessionId;

  /// Native id the caller should persist onto the session-member binding
  /// (cursor pre-allocated / codex+opencode captured). `null` for `clientPinned`
  /// CLIs (native id == [taskId]) and when nothing new was resolved.
  final String? nativeSessionIdToPersist;

  /// Resolved agent identity value for this launch; keys
  /// [nativeSessionIdToPersist] on the session/binding.
  final String? toolValue;

  /// CLI `--team-name` and config-profiles member runtime directory.
  final String cliTeamName;
  final String memberConfigDir;
  final List<String> resolvedRoots;
  final List<SessionHomeWarning> warnings;
}

/// Config result plus the semantic argv context for one seat launch.
///
/// Executable and argv are assembled once at the seat boundary
/// ([LaunchCommandBuilder.prepareTuiLaunchCommand]) and never inside the
/// terminal transport.
typedef PreparedSeatLaunch = ({
  SeatLaunchConfig config,
  CliLaunchContext launchContext,
});

/// Staging result for simple/team connect: the prepared launch plus warnings
/// and the CLI path resolved on the remote work plane (empty when local).
typedef PreparedSeatConnect = ({
  PreparedSeatLaunch launch,
  List<SessionHomeWarning> warnings,
  String remoteCliPath,
});
