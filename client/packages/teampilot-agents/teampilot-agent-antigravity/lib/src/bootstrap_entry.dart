import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'capabilities/acp_adapter_installer.dart';

final class AntigravityBootstrapEntry implements CliBootstrapEntry {
  const AntigravityBootstrapEntry({
    required this.storage,
    required this.acpInstaller,
  });

  final AgentHomeStorage storage;
  final AntigravityAcpAdapterInstaller acpInstaller;
}
