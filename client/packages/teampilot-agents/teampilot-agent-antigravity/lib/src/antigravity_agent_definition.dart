import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'native_commands.dart';
import 'mcp.dart';
import 'session_usage.dart';
import 'acp.dart';
import 'hook_support.dart';
import 'hook_writer.dart';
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
    AntigravityHookWriter(),
    AntigravityAcpCapability(),
    AntigravitySessionUsageCapability(),
    AntigravityMcpCapability(),
    AntigravityNativeCommands(),
    antigravityHookSupport,
    CacheLayoutCapability([]),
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

  @override
  AgentUiFactory get ui => const _AntigravityUiFactory();
}

final class _AntigravityUiFactory implements AgentUiFactory {
  const _AntigravityUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async => false;
}
