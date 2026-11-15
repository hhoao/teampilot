import 'package:teampilot_common/agent_id.dart';
import '../../../cli/registry/capabilities/team_behavior_capability.dart';
import '../../../cli/registry/cli_tool_registry.dart';

bool ptyQuietEndsTurn(AgentIdentityRef cli, {CliToolRegistry? registry}) {
  final cap = (registry ?? CliToolRegistry.builtIn())
      .capability<TeamBehaviorCapability>(cli);
  return cap?.requiresPtyFallback ?? false;
}
