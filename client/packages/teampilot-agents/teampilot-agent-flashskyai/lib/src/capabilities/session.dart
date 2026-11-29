import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// flashskyai session capability: noop lifecycle + standard CONFIG_DIR layout.
final class FlashskyaiCliSessionCapability extends NoopCliSessionCapability {
  const FlashskyaiCliSessionCapability();

  @override
  List<String> get configDirEnvKeys => const [
    'HOME',
    'USERPROFILE',
    'FLASHSKYAI_CONFIG_DIR',
    'FLASHSKYAI_SESSION_HOME_DIR',
  ];
}
