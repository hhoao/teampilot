import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// ACP owns the transcript. `COPILOT_HOME` is the isolated config directory.
final class CopilotCliSessionCapability extends NoopCliSessionCapability {
  const CopilotCliSessionCapability();

  @override
  List<String> get configDirEnvKeys => const [
    'HOME',
    'USERPROFILE',
    'COPILOT_HOME',
  ];
}
