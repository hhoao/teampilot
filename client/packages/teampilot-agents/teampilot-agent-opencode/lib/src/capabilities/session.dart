import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// opencode session capability: noop lifecycle + standard CONFIG_DIR layout.
final class OpencodeCliSessionCapability extends NoopCliSessionCapability {
  const OpencodeCliSessionCapability();

  @override
  List<String> get configDirEnvKeys => const [
    'HOME',
    'USERPROFILE',
    'OPENCODE_CONFIG_DIR',
  ];
}
