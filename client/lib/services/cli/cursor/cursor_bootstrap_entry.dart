import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';

final class CursorBootstrapEntry implements CliBootstrapEntry {
  const CursorBootstrapEntry({
    required this.credentialsService,
    this.agentModelsService,
  });

  final CursorProviderCredentialsService credentialsService;
  final CursorAgentModelsService? agentModelsService;
}
