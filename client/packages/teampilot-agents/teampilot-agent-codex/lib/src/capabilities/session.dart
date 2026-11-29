import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Codex session capability: noop lifecycle + standard CONFIG_DIR layout.
final class CodexCliSessionCapability extends NoopCliSessionCapability {
  const CodexCliSessionCapability();

  @override
  List<String> get configDirEnvKeys => const [
    'HOME',
    'USERPROFILE',
    'CODEX_HOME',
  ];
}
