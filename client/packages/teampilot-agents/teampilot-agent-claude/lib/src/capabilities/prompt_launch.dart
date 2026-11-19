import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class ClaudePromptLaunch implements CliLaunchArgProvider {
  const ClaudePromptLaunch();

  @override
  Iterable<CliLaunchArgContribution> buildLaunchArgs(
    CliLaunchContext context,
  ) sync* {
    final appendFile = context.appendSystemPromptFile?.trim() ?? '';
    if (appendFile.isEmpty) return;
    yield CliLaunchArgContribution(
      key: 'claude-prompt',
      phase: LaunchArgPhase.prompt,
      args: ['--append-system-prompt-file', appendFile],
    );
  }
}
