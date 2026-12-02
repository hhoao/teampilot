import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'acp.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
import 'hook_writer.dart';
import 'mcp.dart';
import 'native_commands.dart';
import 'prompt.dart';
import 'session_usage.dart';

@TeampilotAgent(
  id: 'doubao',
  displayName: 'Doubao CLI',
  icon: 'packages/teampilot_agent_doubao/assets/doubao.svg',
)
final class DoubaoAgentDefinition implements AgentDefinition {
  DoubaoAgentDefinition(this.context);

  final AgentContext context;

  @override
  AgentId get id => const AgentId('doubao');

  @override
  Iterable<AgentCapability> get capabilities => const [
    DoubaoPromptCapability(),
    DoubaoAiHistoryCapability(),
    const DoubaoAcpToolCallMapper(),
    DoubaoHookWriter(),
    DoubaoAcpCapability(),
    DoubaoSessionUsageCapability(),
    DoubaoMcpCapability(),
    DoubaoNativeCommands(),
    HookSupportCapability({}),
    CacheLayoutCapability([]),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Doubao CLI',
    icon: 'packages/teampilot_agent_doubao/assets/doubao.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'acp'},
    iconKey: 'doubao',
    usageColor: 0xFF3D7EFF,
  );
}
