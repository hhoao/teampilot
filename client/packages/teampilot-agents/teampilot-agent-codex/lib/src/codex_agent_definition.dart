import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'terminal_behavior.dart';
import 'native_commands.dart';
import 'team_behavior.dart';
import 'chat_interaction.dart';
import 'session_usage.dart';
import 'acp.dart';
import 'hook_support.dart';
import 'hook_writer.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
import 'prompt.dart';
import 'capabilities/workspace_trust.dart';

/// Shared-cache mirror layout owned by the codex package.
const codexCacheBindings = <CliCacheBinding>[
  CliCacheBinding(cacheRel: 'tmp-plugins', toolRel: '.tmp/plugins'),
  CliCacheBinding(cacheRel: 'plugins-cache', toolRel: 'plugins/cache'),
  CliCacheBinding(
    cacheRel: 'remote-plugin-catalog',
    toolRel: 'cache/remote_plugin_catalog',
  ),
];

/// Codex caches are machine-local; remote sessions must start without `.tmp`.
const codexCacheLayout = CacheLayoutCapability(
  codexCacheBindings,
  remoteDiscardPaths: ['.tmp'],
);

@TeampilotAgent(
  id: 'codex',
  displayName: 'Codex',
  icon: 'packages/teampilot_agent_codex/assets/codex.svg',
)
final class CodexAgentDefinition implements AgentDefinition {
  CodexAgentDefinition(this.context);

  // 10.3 capabilities will consume context.ports.
  final AgentContext context;

  @override
  AgentId get id => const AgentId('codex');

  @override
  Iterable<AgentCapability> get capabilities => [
    const CodexPromptCapability(),
    CodexAiHistoryCapability(),
    const CodexAcpToolCallMapper(),
    CodexHookWriter(),
    CodexAcpCapability(),
    CodexSessionUsageCapability(),
    CodexChatInteraction(),
    CodexTeamBehavior(),
    CodexNativeCommands(),
    CodexTerminalBehavior(),
    codexHookSupport,
    codexCacheLayout,
    const CodexWorkspaceTrustCapability(),
    // Shared-cache mirrors that are regenerated on demand; no durable state.
    const DeclaredSessionCleanupCapability(
      disposableCachePaths: [
        '.tmp/plugins',
        'plugins/cache',
        'cache/remote_plugin_catalog',
      ],
    ),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Codex',
    icon: 'packages/teampilot_agent_codex/assets/codex.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'openai',
    usageColor: 0xFF10A37F,
  );
}
