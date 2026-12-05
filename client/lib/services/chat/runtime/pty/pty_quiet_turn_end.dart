import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';

bool ptyQuietEndsTurn(
  AgentId cli, {
  required AgentExecutionCapabilities registry,
}) {
  final cap = registry.capability<TeamBehaviorCapability>(cli);
  return cap?.requiresPtyFallback ?? false;
}
