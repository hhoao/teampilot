import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class CodexModelLaunch implements CliLaunchArgProvider {
  const CodexModelLaunch();

  @override
  Iterable<CliLaunchArgContribution> buildLaunchArgs(
    CliLaunchContext context,
  ) sync* {
    final model = context.member.model.trim();
    if (model.isEmpty) return;

    yield CliLaunchArgContribution(
      key: 'codex-model',
      phase: LaunchArgPhase.model,
      args: ['-m', model],
    );
  }
}
