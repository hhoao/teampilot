import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class DoubaoCliSessionCapability extends NoopCliSessionCapability {
  const DoubaoCliSessionCapability();

  @override
  List<String> get configDirEnvKeys => const [
    'HOME',
    'USERPROFILE',
    'DOUBAO_SESSION_DIR',
  ];
}
