import 'package:teampilot_agent_api/teampilot_agent_api.dart';

// Keep in sync with app-side services/cli/claude/capabilities/native_commands.dart until Spec 10 converges them.
/// Claude Code's native slash commands, exposed through the agent api
/// contract so the app never needs an agent-specific widget/branch.
final class ClaudeNativeCommands implements NativeCommandCapability {
  const ClaudeNativeCommands();

  @override
  List<NativeCommand> get commands => const [
    NativeCommand(
      name: 'goal',
      description: NativeCommandDescription.goal,
      argumentHint: '<objective>',
    ),
    NativeCommand(
      name: 'compact',
      description: NativeCommandDescription.compact,
      argumentHint: '[instructions]',
    ),
    NativeCommand(name: 'plan', description: NativeCommandDescription.plan),
    NativeCommand(name: 'help', description: NativeCommandDescription.help),
  ];
}
