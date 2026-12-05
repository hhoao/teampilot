import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Gemini session capability: noop lifecycle + standard CONFIG_DIR layout.
final class GeminiCliSessionCapability extends NoopCliSessionCapability {
  const GeminiCliSessionCapability();

  @override
  List<String> get configDirEnvKeys => const [
    'HOME',
    'USERPROFILE',
    'GEMINI_CONFIG_DIR',
  ];
}
