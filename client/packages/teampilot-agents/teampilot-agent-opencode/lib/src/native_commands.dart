import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class OpencodeNativeCommands implements NativeCommandCapability {
  const OpencodeNativeCommands();

  @override
  List<NativeCommand> get commands => const [
    NativeCommand(
      name: 'compact',
      description: NativeCommandDescription.compact,
      argumentHint: '[instructions]',
    ),
    NativeCommand(name: 'help', description: NativeCommandDescription.help),
  ];
}
