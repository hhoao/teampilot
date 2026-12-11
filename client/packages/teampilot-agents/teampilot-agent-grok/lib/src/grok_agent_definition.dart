import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'native_commands.dart';
import 'session_usage.dart';
import 'acp.dart';
import 'hook_support.dart';
import 'hook_writer.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
import 'prompt.dart';
import 'mcp.dart';

@TeampilotAgent(
  id: 'grok',
  displayName: 'Grok',
  icon: 'packages/teampilot_agent_grok/assets/grok.svg',
)
final class GrokAgentDefinition implements AgentDefinition {
  GrokAgentDefinition(this.context);

  // 10.3 capabilities will consume context.ports.
  final AgentContext context;

  @override
  AgentId get id => const AgentId('grok');

  @override
  Iterable<AgentCapability> get capabilities => const [
    GrokMcpCapability(),
    GrokPromptCapability(),
    GrokAiHistoryCapability(),
    GrokAcpToolCallMapper(),
    GrokHookWriter(),
    GrokAcpCapability(),
    GrokSessionUsageCapability(),
    GrokNativeCommands(),
    grokHookSupport,
    CacheLayoutCapability([]),
    // `logs` is debug output.
    const DeclaredSessionCleanupCapability(disposableLogPaths: ['logs']),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Grok',
    icon: 'packages/teampilot_agent_grok/assets/grok.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'grok',
    usageColor: 0xFF111111,
  );
}
