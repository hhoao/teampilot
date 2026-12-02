import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'acp.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
import 'hook_support.dart';
import 'hook_writer.dart';
import 'mcp.dart';
import 'prompt.dart';
import 'session_usage.dart';

@TeampilotAgent(
  id: 'copilot',
  displayName: 'GitHub Copilot',
  icon: 'packages/teampilot_agent_copilot/assets/copilot.svg',
)
final class CopilotAgentDefinition implements AgentDefinition {
  CopilotAgentDefinition(this.context);

  final AgentContext context;

  @override
  AgentId get id => const AgentId('copilot');

  @override
  Iterable<AgentCapability> get capabilities => const [
    CopilotPromptCapability(),
    CopilotAiHistoryCapability(),
    CopilotAcpToolCallMapper(),
    CopilotHookWriter(),
    CopilotAcpCapability(),
    CopilotSessionUsageCapability(),
    CopilotMcpCapability(),
    copilotHookSupport,
    CacheLayoutCapability([]),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'GitHub Copilot',
    icon: 'packages/teampilot_agent_copilot/assets/copilot.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'copilot',
    usageColor: 0xFF1F2328,
  );
}
