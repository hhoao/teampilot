import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Antigravity advertises native commands through ACP
/// (`available_commands_update`), so the static surface stays empty.
final class AntigravityNativeCommands implements NativeCommandCapability {
  const AntigravityNativeCommands();

  @override
  List<NativeCommand> get commands => const [];
}
