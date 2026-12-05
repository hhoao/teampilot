import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class FlashskyaiNativeCommands implements NativeCommandCapability {
  const FlashskyaiNativeCommands();

  @override
  List<NativeCommand> get commands => const [
    NativeCommand(name: 'help', description: NativeCommandDescription.help),
  ];
}
