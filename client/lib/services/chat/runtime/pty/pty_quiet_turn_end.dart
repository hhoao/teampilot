import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../cli/registry/agent_ports/agent_catalog.dart';

bool ptyQuietEndsTurn(AgentIdentityRef cli, {AgentCatalog? registry}) {
  final cap = (registry ?? AgentCatalog.instance)
      .executionCapability<TeamBehaviorCapability>(cli);
  return cap?.requiresPtyFallback ?? false;
}
