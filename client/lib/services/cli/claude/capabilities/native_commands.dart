import '../../registry/capabilities/native_command_capability.dart';

// Keep in sync with package:teampilot_agent_claude's ClaudeNativeCommands until Spec 10 converges them.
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
