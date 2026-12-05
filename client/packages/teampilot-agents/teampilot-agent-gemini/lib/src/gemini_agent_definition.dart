import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'native_commands.dart';
import 'mcp.dart';
import 'session_usage.dart';
import 'acp.dart';
import 'hook_writer.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
import 'prompt.dart';

@TeampilotAgent(
  id: 'gemini',
  displayName: 'Gemini',
  icon: 'packages/teampilot_agent_gemini/assets/gemini.svg',
)
final class GeminiAgentDefinition implements AgentDefinition {
  GeminiAgentDefinition(this.context);

  // 10.3 capabilities will consume context.ports.
  final AgentContext context;

  @override
  AgentId get id => const AgentId('gemini');

  @override
  Iterable<AgentCapability> get capabilities => const [
    GeminiPromptCapability(),
    GeminiAiHistoryCapability(),
    const GeminiAcpToolCallMapper(),
    GeminiHookWriter(),
    GeminiAcpCapability(),
    GeminiSessionUsageCapability(),
    GeminiMcpCapability(),
    GeminiNativeCommands(),
    HookSupportCapability({}),
    // No shared-cache mirror: ACP sessions run terminal-less with an isolated
    // sessionToolDir and read no global cache dir (Spec 10.4).
    CacheLayoutCapability([]),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Gemini',
    icon: 'packages/teampilot_agent_gemini/assets/gemini.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'gemini',
    usageColor: 0xFF4285F4,
  );
}
