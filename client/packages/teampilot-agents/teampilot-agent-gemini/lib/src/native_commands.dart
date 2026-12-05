import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Gemini has no curated TeamPilot native-command surface in this phase.
final class GeminiNativeCommands implements NativeCommandCapability {
  const GeminiNativeCommands();

  @override
  List<NativeCommand> get commands => const [];
}
