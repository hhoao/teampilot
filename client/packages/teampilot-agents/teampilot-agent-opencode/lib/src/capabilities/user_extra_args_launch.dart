import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

final class OpencodeUserExtraArgsLaunch implements CliLaunchArgProvider {
  const OpencodeUserExtraArgsLaunch();

  @override
  Iterable<CliLaunchArgContribution> buildLaunchArgs(
    CliLaunchContext context,
  ) sync* {
    final teamArgs = splitArgs(context.team.extraArgs);
    if (teamArgs.isNotEmpty) {
      yield CliLaunchArgContribution(
        key: 'opencode-user-extra-args.team',
        phase: LaunchArgPhase.user,
        args: teamArgs,
      );
    }

    final memberArgs = splitArgs(context.member.extraArgs);
    if (memberArgs.isNotEmpty) {
      yield CliLaunchArgContribution(
        key: 'opencode-user-extra-args.member',
        phase: LaunchArgPhase.user,
        args: memberArgs,
      );
    }
  }
}