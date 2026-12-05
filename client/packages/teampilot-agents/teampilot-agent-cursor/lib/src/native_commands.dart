import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class CursorNativeCommands implements NativeCommandCapability {
  const CursorNativeCommands();

  @override
  List<NativeCommand> get commands => const [
    NativeCommand(
      name: 'goal',
      description: NativeCommandDescription.goal,
      argumentHint: '<objective>',
      availability: NativeCommandAvailability.experimental,
    ),
    NativeCommand(name: 'help', description: NativeCommandDescription.help),
  ];
}
