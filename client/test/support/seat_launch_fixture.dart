import 'package:teampilot/services/chat/launch/connect/launch_command_builder.dart';
import 'package:teampilot/services/chat/launch/session/seat_launch_config.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

/// Builds a [PreparedSeatLaunch] for tests that only need a config plan plus
/// launch context.
PreparedSeatLaunch testSeatLaunch({
  required SeatLaunchConfig plan,
  required CliLaunchContext launchContext,
}) => (config: plan, launchContext: launchContext);

/// Staging result fixture for ACP/simple/team prepare closures.
PreparedSeatConnect testSeatConnect({
  required PreparedSeatLaunch launch,
  List<SessionHomeWarning> warnings = const [],
  String remoteCliPath = '',
}) => (launch: launch, warnings: warnings, remoteCliPath: remoteCliPath);

/// Minimal launch prep for a team member.
PreparedSeatLaunch testSeatLaunchForTeam({
  required TeamProfile team,
  required TeamMemberConfig member,
  String? sessionTeam,
  String workingDirectory = '',
  List<String> additionalDirectories = const [],
}) {
  final runtimeTeam = sessionTeam?.trim().isNotEmpty == true
      ? sessionTeam!.trim()
      : team.name.trim();
  return (
    config: SeatLaunchConfig(
      env: const {},
      resume: false,
      taskId: '',
      cliTeamName: runtimeTeam,
      memberConfigDir: '',
      resolvedRoots: const [],
    ),
    launchContext: CliLaunchContext(
      team: team,
      member: member,
      launchSecurityPolicy: LaunchSecurityPolicy.fullAccess,
      sessionTeam: runtimeTeam,
      workingDirectory: workingDirectory,
      additionalDirectories: additionalDirectories,
    ),
  );
}

/// Resolves the production TUI command for tests that spawn a real/fake shell.
TuiLaunchCommand testTuiLaunchCommand({
  required TeamProfile team,
  required TeamMemberConfig member,
  String? sessionTeam,
  String workingDirectory = '',
  List<String> additionalDirectories = const [],
  String? fixedSessionId,
  String? resumeSessionId,
  Map<String, String>? extraEnvironment,
  String executable = 'flashskyai',
}) => LaunchCommandBuilder.prepareTuiLaunchCommand(
  executionCapabilities: AgentCatalog.instance.executionCapabilities,
  cliRegistry: AgentCatalog.instance,
  executable: executable,
  launchContext: CliLaunchContext(
    team: team,
    member: member,
    launchSecurityPolicy: LaunchSecurityPolicy.fullAccess,
    sessionTeam: sessionTeam?.trim().isNotEmpty == true
        ? sessionTeam!.trim()
        : team.name.trim(),
    workingDirectory: workingDirectory,
    additionalDirectories: additionalDirectories,
  ),
  workingDirectory: workingDirectory,
  fixedSessionId: fixedSessionId,
  resumeSessionId: resumeSessionId,
  extraEnvironment: extraEnvironment,
);
