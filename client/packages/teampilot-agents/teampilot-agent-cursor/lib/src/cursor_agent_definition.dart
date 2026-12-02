import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'native_commands.dart';
import 'mcp.dart';
import 'chat_interaction.dart';
import 'hook_support.dart';
import 'hook_writer.dart';
import 'team_behavior.dart';
import 'prompt.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
import 'acp.dart';
import 'capabilities/session_lifecycle.dart';
import 'capabilities/session_cleanup.dart';
import 'capabilities/workspace_trust.dart';

/// Shared-cache mirror layout owned by the cursor package.
const cursorCacheBindings = <CliCacheBinding>[
  CliCacheBinding(
    cacheRel: 'plugins/cache',
    toolRel: 'home/.cursor/plugins/cache',
  ),
  CliCacheBinding(
    cacheRel: 'statsig-cache.json',
    toolRel: 'home/.cursor/statsig-cache.json',
    isFile: true,
  ),
];

@TeampilotAgent(
  id: 'cursor',
  displayName: 'Cursor',
  icon: 'packages/teampilot_agent_cursor/assets/cursor.svg',
)
final class CursorAgentDefinition implements AgentDefinition {
  CursorAgentDefinition(this.context);

  // 10.3 capabilities will consume context.ports.
  final AgentContext context;

  @override
  AgentId get id => const AgentId('cursor');

  @override
  Iterable<AgentCapability> get capabilities => [
    const CursorAcpCapability(),
    CursorAiHistoryCapability(),
    const CursorAcpToolCallMapper(),
    CursorPromptCapability(),
    CursorTeamBehavior(),
    CursorHookWriter(),
    CursorChatInteraction(),
    CursorSessionLifecycleCapability(),
    CursorMcpCapability(),
    CursorNativeCommands(),
    cursorHookSupport,
    CacheLayoutCapability(cursorCacheBindings),
    const CursorWorkspaceTrustCapability(),
    const CursorSessionCleanupCapability(),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Cursor',
    icon: 'packages/teampilot_agent_cursor/assets/cursor.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'cursor',
    usageColor: 0xFF2F80ED,
  );
}
