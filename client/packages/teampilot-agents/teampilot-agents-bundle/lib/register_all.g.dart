// GENERATED CODE - DO NOT MODIFY BY HAND
import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_common/teampilot_common.dart' as common;
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart' as a0;

void registerAllAgents(api.AgentRegistry registry, api.AgentContext context) {
  registry.defaultId = const common.AgentId('claude');
  registry.register(a0.ClaudeAgentDefinition(context));
}
