import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Grok session lifecycle: noop (the ACP session owns the transcript).
final class GrokCliSessionCapability extends NoopCliSessionCapability {
  const GrokCliSessionCapability();

  @override
  List<String> get configDirEnvKeys => const [
    'HOME',
    'USERPROFILE',
    'GROK_HOME',
  ];
}
