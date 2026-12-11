import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'native_commands.dart';
import 'mcp.dart';
import 'session_usage.dart';
import 'acp.dart';
import 'hook_support.dart';
import 'hook_writer.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
import 'prompt.dart';
import 'headless.dart';

@TeampilotAgent(
  id: 'antigravity',
  displayName: 'Antigravity',
  icon: 'packages/teampilot_agent_antigravity/assets/antigravity.svg',
)
final class AntigravityAgentDefinition implements AgentDefinition {
  AntigravityAgentDefinition(this.context);

  // 10.3 capabilities will consume context.ports.
  final AgentContext context;

  @override
  AgentId get id => const AgentId('antigravity');

  @override
  Iterable<AgentCapability> get capabilities => const [
    AntigravityHeadlessCapability(),
    AntigravityPromptCapability(),
    AntigravityAiHistoryCapability(),
    const AntigravityAcpToolCallMapper(),
    AntigravityHookWriter(),
    AntigravityAcpCapability(),
    AntigravitySessionUsageCapability(),
    AntigravityMcpCapability(),
    AntigravityNativeCommands(),
    antigravityHookSupport,
    CacheLayoutCapability([]),
    // npm's package cache inside the CLI home; regenerated on install. home/.gemini is durable state.
    DeclaredSessionCleanupCapability(disposableCachePaths: ['home/.npm']),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Antigravity',
    icon: 'packages/teampilot_agent_antigravity/assets/antigravity.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'gemini',
    usageColor: 0xFF34A853,
  );
}
