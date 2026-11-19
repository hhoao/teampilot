import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class ClaudeModelLaunch implements CliLaunchArgProvider {
  const ClaudeModelLaunch();

  @override
  Iterable<CliLaunchArgContribution> buildLaunchArgs(
    CliLaunchContext context,
  ) sync* {
    final model = context.member.model.trim();
    final settings = context.settingsPath?.trim() ?? '';
    if (model.isEmpty && settings.isEmpty) return;

    yield CliLaunchArgContribution(
      key: 'claude-model-settings',
      phase: LaunchArgPhase.model,
      args: [
        if (model.isNotEmpty) ...['--model', model],
        if (settings.isNotEmpty) ...['--settings', settings],
      ],
    );
  }
}
