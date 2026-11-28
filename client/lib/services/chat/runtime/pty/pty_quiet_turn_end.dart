import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../cli/registry/agent_ports/agent_catalog.dart';

bool ptyQuietEndsTurn(AgentId cli, {AgentExecutionCapabilities? registry}) {
  final cap = (registry ?? defaultExecutionCapabilities)
      .capability<TeamBehaviorCapability>(cli);
  return cap?.requiresPtyFallback ?? false;
}
