import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../cli/registry/agent_ports/app_agent_registry.dart';

bool ptyQuietEndsTurn(AgentIdentityRef cli, {AppAgentRegistry? registry}) {
  final cap = (registry ?? AppAgentRegistry.instance)
      .executionCapability<TeamBehaviorCapability>(cli);
  return cap?.requiresPtyFallback ?? false;
}
