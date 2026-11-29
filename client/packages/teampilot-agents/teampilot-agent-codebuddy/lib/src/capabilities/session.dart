import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// CodeBuddy session capability: no persistent CLI session to manage (ACP
/// sessions live in the app-owned transcript) + the standard CONFIG_DIR
/// layout, pointed at `CODEBUDDY_CONFIG_DIR` by the ACP capability.
final class CodebuddyCliSessionCapability extends NoopCliSessionCapability {
  const CodebuddyCliSessionCapability();

  @override
  List<String> get configDirEnvKeys => const [
    'HOME',
    'USERPROFILE',
    'CODEBUDDY_CONFIG_DIR',
  ];
}
